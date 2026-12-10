# Repository Guidelines for Agents

## Project Layout

- `Packages/Package.swift` defines both `TokieCore` and `TokieTracking` products (and their test targets) from sources under `Packages/TokieCore/` and `Packages/TokieTracking/`.
- `Tokie.xcodeproj` is gitignored and generated from `project.yml` via `xcodegen generate`.

## Canonical Commands

Use the `Makefile` targets instead of ad-hoc build commands:

- `make test` — runs Swift tests (`TokieCoreTests` and `TokieTrackingTests`) and Python release script tests.
- `make build` — regenerates `Tokie.xcodeproj` and builds the `Tokie` scheme (`Debug`).
- `make build-release` — regenerates `Tokie.xcodeproj` and builds the `Tokie` scheme (`Release`, `CODE_SIGNING_ALLOWED=NO`).
- `make clean` — removes any stray in-repo build or SwiftPM artifacts (`build/`, `dist/`, `.build/`, `.swiftpm/`, `Tokie.xcodeproj/-Xcc`).

## Build Cache Hygiene

Keep build caches outside the repository so working tree size stays small and dependencies are not cloned repeatedly:

- Never create ad-hoc build output directories under `build/` (such as `-derivedDataPath build/dd`, `build/dd-release`, `build/DerivedData`, or `OBJROOT=build/obj`) during local development.
- Always omit `-derivedDataPath` locally so `xcodebuild` shares Xcode's default DerivedData directory (`~/Library/Developer/Xcode/DerivedData/`).
- Always pass `--scratch-path ~/Library/Caches/tokie/swiftpm` (or use `make test`) when running `swift test` or `swift build` on `Packages/`.
- If running inside a restricted sandbox where `~/Library` is not writable, pass `SWIFTPM_SCRATCH=/tmp/tokie-swiftpm` and/or `DERIVED_DATA=/tmp/tokie-derived-data` instead of writing into `build/` or `Packages/.build/`.
