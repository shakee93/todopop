# Contributing to Daymark

Thanks for your interest! Daymark is a small, native SwiftUI menu bar app built with Swift
Package Manager.

## Getting set up

You need the Swift toolchain (Xcode or the Command Line Tools — `xcode-select --install`).

```sh
git clone https://github.com/<owner>/daymark.git
cd daymark
make test     # run the headless logic checks
make run      # build the .app and launch it in the menu bar
```

## Project layout

```
Sources/
  DaymarkKit/      Pure logic + persistence (no UI). Fully unit-testable.
  DaymarkUI/       SwiftUI views (TodoPanelView is the public entry point).
  Daymark/         The menu bar app — @main, MenuBarExtra, AppDelegate.
  DaymarkPreview/  Renders TodoPanelView in a window with seeded data (visual checks).
  DaymarkCheck/    Headless logic test runner (no XCTest needed).
```

## Before you open a PR

- **Keep logic in `DaymarkKit`** where possible, and cover it with a check in
  `Sources/DaymarkCheck/main.swift`. Run `make test` — all checks must pass.
- **Build clean:** `swift build -c release` should produce no warnings.
- Match the surrounding code style (no extra dependencies; the app is intentionally
  dependency-free).
- For UI changes, a before/after screenshot is appreciated. You can render the panel without
  the menu bar via `swift run DaymarkPreview` (see `DAYMARK_SCENARIO` in the README).

## Reporting bugs

Open an issue with your macOS version, what you did, and what happened (a crash report from
`~/Library/Logs/DiagnosticReports/` is gold).
