#!/usr/bin/env bash
set -euo pipefail

: "${APP_PATH:?APP_PATH is required}"
: "${VERSION:?VERSION is required}"
: "${OUTPUT_DIR:?OUTPUT_DIR is required}"
: "${SIGN_IDENTITY:?SIGN_IDENTITY is required}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/.." && pwd)"

TOKIE_ENTITLEMENTS="$REPO_ROOT/Apps/Tokie/Resources/Tokie.entitlements"
HELPER_ENTITLEMENTS="$REPO_ROOT/Apps/TokieHelper/Resources/TokieHelper.entitlements"

if [[ ! -d "$APP_PATH" ]]; then
  echo "Error: APP_PATH does not exist: $APP_PATH" >&2
  exit 1
fi

HELPER_APP="$APP_PATH/Contents/Library/LoginItems/TokieHelper.app"
CLI_BIN="$APP_PATH/Contents/Helpers/tokie"
LAUNCH_AGENT_PLIST="$APP_PATH/Contents/Library/LaunchAgents/com.tokie.helper.plist"
SPARKLE_FRAMEWORK="$APP_PATH/Contents/Frameworks/Sparkle.framework"
INFO_PLIST="$APP_PATH/Contents/Info.plist"

for required_path in "$HELPER_APP" "$CLI_BIN" "$LAUNCH_AGENT_PLIST" "$SPARKLE_FRAMEWORK" "$INFO_PLIST"; do
  if [[ ! -e "$required_path" ]]; then
    echo "Error: missing required bundle component: $required_path" >&2
    exit 1
  fi
done

if [[ -e "$HELPER_APP/Contents/Frameworks/Sparkle.framework" ]]; then
  echo "Error: Sparkle.framework must not be embedded inside TokieHelper.app" >&2
  exit 1
fi

for key in SUFeedURL SUPublicEDKey; do
  val="$(/usr/libexec/PlistBuddy -c "Print :$key" "$INFO_PLIST" 2>/dev/null || true)"
  if [[ -z "$val" ]]; then
    echo "Error: missing or empty Info.plist key: $key" >&2
    exit 1
  fi
done

sandbox_tokie="$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.app-sandbox" "$TOKIE_ENTITLEMENTS" 2>/dev/null || true)"
sandbox_helper="$(/usr/libexec/PlistBuddy -c "Print :com.apple.security.app-sandbox" "$HELPER_ENTITLEMENTS" 2>/dev/null || true)"
if [[ "$sandbox_tokie" == "true" || "$sandbox_helper" == "true" ]]; then
  echo "Error: App Sandbox must remain disabled in entitlements" >&2
  exit 1
fi

echo "==> Signing nested binaries inside-out with identity: $SIGN_IDENTITY"
codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$CLI_BIN"

codesign --force --options runtime --timestamp --entitlements "$HELPER_ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$HELPER_APP"

if [[ -d "$SPARKLE_FRAMEWORK/Versions/Current" ]]; then
  SPARKLE_VER_DIR="$SPARKLE_FRAMEWORK/Versions/Current"
elif [[ -d "$SPARKLE_FRAMEWORK/Versions/B" ]]; then
  SPARKLE_VER_DIR="$SPARKLE_FRAMEWORK/Versions/B"
else
  SPARKLE_VER_DIR="$SPARKLE_FRAMEWORK/Versions/A"
fi

for xpc in "$SPARKLE_VER_DIR"/XPCServices/*.xpc; do
  if [[ -d "$xpc" ]]; then
    codesign --force --options runtime --timestamp --preserve-metadata=entitlements --sign "$SIGN_IDENTITY" "$xpc"
  fi
done

if [[ -e "$SPARKLE_VER_DIR/Autoupdate" ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$SPARKLE_VER_DIR/Autoupdate"
fi

if [[ -d "$SPARKLE_VER_DIR/Updater.app" ]]; then
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$SPARKLE_VER_DIR/Updater.app"
fi

codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$SPARKLE_FRAMEWORK"

codesign --force --options runtime --timestamp --entitlements "$TOKIE_ENTITLEMENTS" --sign "$SIGN_IDENTITY" "$APP_PATH"

echo "==> Verifying code signature"
codesign --verify --deep --strict --verbose=2 "$APP_PATH"

mkdir -p "$OUTPUT_DIR"
DMG_PATH="$OUTPUT_DIR/Tokie-${VERSION}.dmg"
ZIP_PATH="$OUTPUT_DIR/Tokie-${VERSION}.zip"
STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tokie-dmg.XXXXXX")"
trap 'rm -rf "$STAGING_DIR"' EXIT

ditto "$APP_PATH" "$STAGING_DIR/Tokie.app"
ln -s /Applications "$STAGING_DIR/Applications"

rm -f "$DMG_PATH" "$ZIP_PATH"
echo "==> Creating DMG at $DMG_PATH"
hdiutil create -volname "Tokie" -srcfolder "$STAGING_DIR" -ov -format UDZO "$DMG_PATH"
codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG_PATH"

if [[ -n "${NOTARY_KEY_PATH:-}" && -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER_ID:-}" ]]; then
  echo "==> Submitting DMG for notarization"
  NOTARY_OUT="$(mktemp "${TMPDIR:-/tmp}/notary-out.XXXXXX.json")"
  set +e
  xcrun notarytool submit "$DMG_PATH" \
    --key "$NOTARY_KEY_PATH" \
    --key-id "$NOTARY_KEY_ID" \
    --issuer "$NOTARY_ISSUER_ID" \
    --wait \
    --output-format json > "$NOTARY_OUT"
  NOTARY_RC=$?
  set -e

  cat "$NOTARY_OUT"
  NOTARY_STATUS="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' "$NOTARY_OUT" 2>/dev/null || true)"
  NOTARY_ID="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$NOTARY_OUT" 2>/dev/null || true)"
  rm -f "$NOTARY_OUT"

  if [[ $NOTARY_RC -ne 0 || "$NOTARY_STATUS" != "Accepted" ]]; then
    echo "Error: Notarization failed (rc=$NOTARY_RC, status=$NOTARY_STATUS)" >&2
    if [[ -n "$NOTARY_ID" ]]; then
      xcrun notarytool log "$NOTARY_ID" \
        --key "$NOTARY_KEY_PATH" \
        --key-id "$NOTARY_KEY_ID" \
        --issuer "$NOTARY_ISSUER_ID" || true
    fi
    exit 1
  fi

  echo "==> Stapling and validating DMG and App"
  xcrun stapler staple "$DMG_PATH"
  xcrun stapler validate "$DMG_PATH"
  xcrun stapler staple "$APP_PATH"
  xcrun stapler validate "$APP_PATH"

  echo "==> Assessing Gatekeeper acceptance"
  spctl --assess --type execute --verbose=4 "$APP_PATH"
else
  echo "==> Skipping notarization (NOTARY_* env vars not set)"
fi

echo "==> Creating Sparkle ZIP archive at $ZIP_PATH"
ditto -c -k --keepParent "$APP_PATH" "$ZIP_PATH"

echo "==> Packaging complete:"
ls -lh "$DMG_PATH" "$ZIP_PATH"
