# Tokie

Tokie is a local-first automatic time tracker for macOS (macOS 14.4+, Swift 6, SwiftUI + AppKit, SQLite/GRDB). A lightweight background menu bar helper (`TokieHelper`) records active apps, window titles, document paths, and browser tabs into a local SQLite database with no cloud account or telemetry. Browse weekly breakdowns in `Tokie.app` or query and export directly from the `tokie` CLI.

## Features

- **Automatic tracking**: Event-driven via `NSWorkspace` notifications (app activation, sleep/wake, screen lock/unlock) with a 1 Hz fallback loop. Records the frontmost app, focused window title, document path (plus inferred `folder/file` paths for VS Code, Cursor, and Zed), and active browser tab URL/title.
- **Weekly Screen Time-style review UI**: Displays seven 00–24 hourly stacked bar charts for the selected week with a live current-time marker, week navigation (`⌘[`, `⌘]`, `⌘T`), stable persisted colors per app/site, and an inspector for week, day, hour, or focused app/website breakdowns (`Esc` steps back out, arrow keys move the selected day or hour). Click the date to jump to any day, search apps, websites, and window titles with `⌘F`, and see how the week or month compares with the same point of the one before.
- **Always-on menu bar helper (`TokieHelper`)**: Registered as a LaunchAgent (`SMAppService.agent`) so closing `Tokie.app` never interrupts tracking. It starts at login on its own; `Tokie.app` can optionally open at login too (**Settings › Tracking › Open Tokie at login**). Shows live tracking status, today's total and top apps, and quick pause (`15 min`, `1 hour`, `Until tomorrow`, `Until resumed`) / resume actions in a native menu bar menu. A pause survives helper restarts and reboots.
- **Idle & call detection**: Configurable idle threshold (5, 15, or 30 minutes; default 5 minutes) that truncates idle tail time when triggered. Automatically suppresses idle detection while the frontmost app holds a display-sleep assertion (e.g. full-screen video or presentations) or during an active call. Call detection checks CoreAudio microphone-input process flags only—never opening audio streams—for Zoom, Microsoft Teams, FaceTime, Slack, Webex, and browser meetings on Google Meet, Teams, Zoom, and Whereby.
- **Privacy-first defaults**:
  - Strips window titles and paths for password managers (1Password, Bitwarden, Apple Passwords, KeePassXC, Keychain Access) and seeds default exclusion rules that drop password manager entries and redact titles containing `"Bank"`.
  - Exclusions you control under **Settings › Privacy**: skip an app, a website (with its subdomains), or windows by title, or record the app without its titles. Right-click any app or website in the main window to exclude it, optionally deleting its past activity.
  - Fail-closed private browsing detection (enabled by default): unconfirmed browser windows record only `"Private"` with no URL or path.
  - Configurable retention (`Forever`, `1 year`, `90 days`, `30 days`) with automatic and manual dictionary cleanup (`Clean Up Now`).
  - Optional title and path stripping on export.
- **Reports & export**: Export `Today`, `Last 7 days`, `This month`, `Last month`, or custom date ranges to **CSV**, **JSON**, or **Markdown** from `Settings › Reports` (save or copy) or via the `tokie` CLI, with optional per-activity rows (`--activities`) and title redaction (`--strip-titles`).
- **CLI & URL scheme**: Bundled `tokie` CLI plus `tokie://` deep links (`tokie://open?view=week|month|settings|privacy|reports&date=YYYY-MM-DD`, `tokie://pause?minutes=30`, `tokie://resume`).

## Browser Support & Permissions

Permissions are checked and requested on demand in **Settings › Permissions** (`⌘,`). Tokie never prompts for permissions during background tracking.

| Permission | Scope | Notes |
| --- | --- | --- |
| **Accessibility** (required) | Window titles, document paths, Firefox & Ladybird URLs | Granted to `TokieHelper`. Firefox address bar reading is opt-in under **Settings › Privacy**. |
| **Automation** (required for websites) | Active tab URL, title, and private-window state via Apple Events (300 ms timeout) | Supports **Safari, Google Chrome, Arc, Brave, Microsoft Edge, and Vivaldi**. |
| **Screen Recording** (optional) | `CGWindowListCopyWindowInfo` window title fallback | Only needed for apps that do not expose window titles over Accessibility. |

## Building & Running

### Requirements

- macOS 14.4 or later
- Xcode 16+ (Swift 6.0)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

### Generate & Build

`Tokie.xcodeproj` is gitignored and generated from `project.yml`:

```sh
make build
```

Or generate the project and open `Tokie.xcodeproj` in Xcode, or invoke `xcodebuild` directly (omitting `-derivedDataPath` so `xcodebuild` shares Xcode's default DerivedData):

```sh
xcodegen generate
xcodebuild -project Tokie.xcodeproj -scheme Tokie -configuration Debug build
```

Run `make clean` to remove any stray local build artifacts (`build/`, `dist/`, `.build/`).

> Note: `project.yml` sets a default `DEVELOPMENT_TEAM`. When building outside the original team, pass `DEVELOPMENT_TEAM=<YOUR_TEAM_ID>` to `xcodebuild` (or update Signing & Capabilities in Xcode). Using a consistent signing identity keeps macOS Accessibility and Automation permissions intact across rebuilds.

### Sample Data

To populate a sample workday and six prior days without affecting real tracking data, set `TOKIE_HOME` to a temporary directory and load the demo week from **Settings › Tracking › Load Sample Week…** or via the CLI:

```sh
TOKIE_HOME=/tmp/tokie-demo tokie demo-seed
```

## CLI Usage

Install the CLI symlink (`~/.local/bin/tokie`) from **Settings › CLI**, or run the bundled binary directly:

```sh
Tokie.app/Contents/Helpers/tokie install-cli
```

Available commands:

```sh
# Tracking state, active app/window, and today's totals
tokie status

# Summary by app and website (defaults to today)
tokie summary [--today|--week|--date YYYY-MM-DD|--from D --to D|--days N] [--json]

# Export tracked time (also accepts -f / md / -o)
tokie export --format csv|json|markdown [range options] [--activities] [--strip-titles] [-o FILE]

# Pause or resume background tracking via TokieHelper
tokie pause [MINUTES]
tokie resume

# Link ~/.local/bin/tokie to the bundled CLI binary
tokie install-cli

# Seed a sample week into the database
tokie demo-seed
```

## Architecture & Data Storage

```text
Apps/
  Tokie/          macOS SwiftUI viewer & native Settings window (com.tokie.app)
  TokieHelper/    Menu bar background agent & socket server (com.tokie.helper)
  Shared/         Shared theme and app icon assets
Tools/
  TokieCLI/       Command-line interface (com.tokie.cli)
Packages/
  Package.swift   Consolidated Swift package manifest (TokieCore + TokieTracking)
  TokieCore/      GRDB/SQLite schema & store, ActivityRecorder (≤900s slices),
                  RuleEngine, UsageReport, Exporter, IPC client, DarwinNotifier
  TokieTracking/  ActivityCollector, AXExtractor, BrowserExtractor,
                  PrivateWindowDetector, IdleMonitor, CallDetector,
                  PermissionProbe, ControlSocketServer
Makefile          Canonical build, test, and cache-cleanup targets
project.yml       XcodeGen specification
docs/             Technical analysis, implementation plan, HTML GUI prototypes
```

All runtime files are stored in `~/Library/Application Support/Tokie/`:

- `tokie.sqlite` — SQLite database (WAL mode, incremental auto-vacuum)
- `helper.sock` — Unix domain socket for `Tokie.app` / `tokie` ↔ `TokieHelper` control IPC
- `helper.lock` — Single-instance lock file for `TokieHelper`

Set `TOKIE_HOME` to override this directory across `Tokie.app`, `TokieHelper`, and `tokie`.

## Testing

Run the Swift package test suites (`TokieCore` and `TokieTracking`) and release script tests:

```sh
make test
```

Or run the Swift tests directly with an external scratch directory:

```sh
swift test --package-path Packages --scratch-path ~/Library/Caches/tokie/swiftpm
```

## Auto-Updates & Releases

Tokie uses [Sparkle 2](https://sparkle-project.org/) to check for updates from GitHub Releases (`https://github.com/limboy/tokie/releases/latest/download/appcast.xml`) and display release notes directly inside the update dialog (`Settings › Updates`, `Tokie › Check for Updates…`, or the menu bar menu).

To build, sign, notarize, and publish a release via GitHub Actions:

```sh
git tag v0.2.0
git push origin v0.2.0
```

Release notes are read from the matching section in `CHANGELOG.md` (if present) or generated from commit messages since the previous tag, then embedded in `appcast.xml` with cumulative history across skipped versions.
