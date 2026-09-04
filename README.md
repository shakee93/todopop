# Daymark

A native macOS **menu bar** todo app. Click the menu bar item to open a panel; add, edit,
complete, reorder, archive, restore, and permanently delete tasks; swipe between days; keep
full history; and roll unfinished tasks forward to today. The menu bar shows today's open-task
count.

Built with SwiftUI (`MenuBarExtra`) + Swift Package Manager. No Xcode required — the
Command Line Tools toolchain is enough. Free, open source (MIT), dependency-free.

<p align="center"><img src="docs/screenshot.png" width="531" alt="Daymark panel"></p>

## Download

Grab the latest `Daymark-vX.Y.Z.zip` from the [**Releases**](../../releases) page, verify its
`.sha256` file if desired, unzip it, and move **Daymark.app** to `/Applications`. It lives in
your menu bar — there's no Dock icon.

Release archives are ad-hoc signed, not Apple-notarized. A downloaded build may therefore be
blocked by Gatekeeper on first launch. Control-click the app → **Open**, or approve it once in
System Settings → Privacy & Security. A build made locally from source normally has no download
quarantine.

## Features

- **Menu bar item** with today's open-task count (`✓ 3`); hides the number at zero. The app
  bundle uses the same checklist symbol for a recognizable Finder/Application icon.
- **Capture and edit** — auto-focused, system-accent inputs for quick-add and search, inline
  rename, and completion toggle. Each row keeps its available title width and exposes a permanent
  vertical actions menu over the trailing edge with Move to, Copy to Clipboard,
  View or Edit Full Task, and Archive. Reopening the main panel always returns the caret to its
  capture field, and every programmatic focus change keeps the accent outline in sync.
  Empty renames are rejected so an accidental blank edit cannot remove a task. The calendar button
  can target another date. Without an explicit choice, main-panel Quick Add uses the currently open
  day, while hotkey Quick Add uses Today.
- **Archive lifecycle** — active tasks are archived instead of deleted. Archive shows every
  archived task, supports title search, Restore, confirmed Delete Permanently, and a confirmed
  **Delete all** action that removes the complete archive in one operation.
- **Active and Completed sections** — both show counts. Completed is collapsible and remembers
  its state; hover its fixed header to archive every completed task for the visible day.
- **Reorder within a day** — drag the `≡` handle on the left of a row; rows reflow live. A
  dedicated handle is used instead of `List` drag so inline editing cannot swallow the grab.
- **Day navigation** — chevrons, horizontal **swipe** on the header, or **⌘[ / ⌘]**.
  A **"Today" pill** appears when you're off today. Content slides in the travel direction.
- **History** — every task is bucketed by day and persisted; navigate to any past/future day.
- **Move between days** — open a task's ⋮ menu → Move to → Today / Tomorrow / Choose Date…. The date action
  uses a compact inline calendar that stays inside the menu-bar panel.
- **Search** — ⌘F searches titles across every day without mixing in Archive.
- **Global Quick Add** — ⌥Space opens a small native panel with Today selected by default. The
  ⋯ menu contains the same action if that shortcut is already reserved by another app. Its
  calendar expands downward without moving the capture field and can choose another date. If
  text is already entered, **Use Date** saves the task and closes Quick Add; with an empty field
  it keeps the panel open and returns focus for typing. Quick Add stays above Daymark's main
  panel and is discarded when it closes or loses focus, so it cannot reappear behind dialogs.
- **Launch at Login** — native macOS registration, toggled in the ⋯ menu. Install Daymark in
  `/Applications` before enabling it.
- **Roll over** — on Today, a "Roll over N" action pulls every unfinished task from earlier
  days into today.
- **Progress** — a slim day-completion bar under the header; footer shows "N of M done" or
  "All done".
- **Safe, versioned storage** — atomic JSON writes, a last-known-good `.bak`, legacy migration,
  corrupt-file preservation, recovery warning, and write blocking when neither copy is valid.
- **iCloud sync** (Mac↔Mac) — deterministic `updatedAt` conflict resolution plus deletion
  tombstones prevent stale copies from resurrecting permanently deleted tasks. See [Sync](#sync).
- Native vibrancy, animated checkboxes, hover states, light/dark automatically.
- **System accent color** — active controls resolve macOS's current Accent color dynamically,
  including changes made while Daymark is running. Warning and destructive actions intentionally
  retain their semantic orange and red colors.

## Project layout

```
Sources/
  DaymarkKit/      Pure logic + versioned JSON persistence (no UI). Unit-testable.
  DaymarkUI/       SwiftUI views (TodoPanelView is the public entry point).
  Daymark/         The menu bar app — @main, MenuBarExtra, AppDelegate.
  DaymarkPreview/  Renders TodoPanelView in a window with seeded data (visual checks).
  DaymarkCheck/    Headless regression runner (no XCTest in Command Line Tools).
Resources/             Info.plist plus the checklist-based macOS app icon.
Scripts/               Reproducible app-icon generator.
Makefile               build / test / app-icon / bundle / run / relaunch / dist.
```

### Why a JSON store instead of SwiftData?

Daymark uses a JSON-file–backed `@Observable` store. It builds reliably under pure SwiftPM
(no Xcode) and its logic is fully testable headlessly. SwiftData is a clean future
migration once Xcode is in the loop.

### Design decisions

- Daymark stays native SwiftUI rather than Electron/Tauri to keep the utility small and make
  menu-bar, trackpad, focus, vibrancy, and system-accent behavior feel native.
- Tasks never roll over silently. The Today footer offers an explicit action and preserves the
  original day until the user accepts it.
- Reordering is ID-based and renumbers each visible completion section, avoiding unstable
  fractional ranks and filtered-index mistakes.
- Destructive confirmation and date selection render inside the existing `MenuBarExtra` panel.
  Native sheets/alerts create transient windows that can disappear when a menu-bar panel loses
  focus. The one intentional native Quick Add `NSPanel` is destroyed whenever it closes or
  resigns key status.
- Persistence mutations remain synchronous on `@MainActor`; the file watcher hops back to the
  main actor before applying external changes. Sorting uses deterministic tie-breakers.

## Sync

Daymark keeps the data file in one of two places:

| Sync | Location                                                                           |
| ---- | ---------------------------------------------------------------------------------- |
| off  | `~/Library/Application Support/Daymark/todos.json` (local only)                    |
| on   | `~/Library/Mobile Documents/com~apple~CloudDocs/Daymark/todos.json` (iCloud Drive) |

The same directory contains `todos.json.bak`, the previous known-good document. If the primary
file is corrupt, Daymark preserves its bytes as `todos.corrupt-<timestamp>.json`, restores the
backup, and shows a non-modal warning. If both primary and backup are unreadable, writes are
blocked instead of replacing recoverable data with an empty database.

Toggle it in the ⋯ menu ("Sync via iCloud"). This is **Tier-1, free sync** — it needs no
Apple Developer account, no code signing, and no Xcode; macOS's iCloud Drive syncs the file
across any Mac signed into your Apple ID. The header shows a small ☁ glyph when sync is on.

How it behaves:

- **Enable** merges local and iCloud items by ID; the newer `updatedAt` wins.
- **Disable** writes your current tasks back to the local file.
- A directory watcher reloads the in-memory list when the file changes underneath the app
  (e.g. another Mac synced an edit), reconciles by `updatedAt`, and ignores its own writes.
- Archive/restore sync as normal item updates. Delete Permanently removes the full item and
  keeps only its ID and deletion timestamp so a stale Mac cannot bring it back.
- Valid empty schema-v2 documents are accepted. Invalid, partial, or unsupported JSON is ignored.

Caveats (inherent to file-based sync):

- File-level iCloud conflicts can still create a conflict copy (`todos 2.json`). Per-item
  reconciliation is deterministic, but this remains personal Mac↔Mac sync rather than a database.
- **Second-Mac first launch:** if iCloud hasn't finished downloading the file yet, give it a
  moment before adding tasks (the download nudge + watcher will fill it in). A future CloudKit
  migration would replace this file-download edge case.
- It is **Mac↔Mac only** — not an iPhone app. True multi-device + iOS wants **CloudKit**
  (or SwiftData+CloudKit), which requires a paid Apple Developer account, code signing, and
  Xcode. That's the planned Tier-2 upgrade.

## Requirements

- macOS 14 or newer (the current bundle deployment target is `14.0`).
- Apple Command Line Tools with Swift 6.0 or newer. Install them once with
  `xcode-select --install`; the full Xcode application is not required.
- Standard macOS tools used by the release target: `make`, `codesign`, `ditto`, and `shasum`.

The current checkout was verified on macOS 26.6.1 (Apple Silicon) with Apple Swift 6.3.3.
Check a machine before building with `xcode-select -p` and `swift --version`.

## Build, install, and run

```sh
make run        # build release, assemble Daymark.app, launch it (appears in menu bar)
make relaunch   # kill any running instance, rebuild, relaunch
make test       # run the headless logic tests (swift run DaymarkCheck)
make app-icon   # regenerate AppIcon.icns from the menu-bar checklist symbol
make bundle     # just assemble Daymark.app
make dist       # test, bundle, sign, verify, zip, and create SHA-256
make clean
```

For a local installation, run `make dist`, quit an older Daymark instance, replace
`/Applications/Daymark.app` with the newly assembled `Daymark.app`, then open the installed
bundle. The JSON database is stored outside the application bundle, so replacing the app does
not remove tasks. Use Finder for the replacement if `/Applications` requires administrator
authorization.

Visual check of the UI without clicking the menu bar item:

```sh
swift run DaymarkPreview                       # mixed sample data
DAYMARK_SCENARIO=empty    swift run DaymarkPreview
DAYMARK_SCENARIO=alldone  swift run DaymarkPreview
DAYMARK_SCENARIO=otherday swift run DaymarkPreview
DAYMARK_SCENARIO=archive-empty     swift run DaymarkPreview
DAYMARK_SCENARIO=archive-populated swift run DaymarkPreview
DAYMARK_SCENARIO=archive-confirmation swift run DaymarkPreview
DAYMARK_SCENARIO=archive-delete-all-confirmation swift run DaymarkPreview
DAYMARK_SCENARIO=archive-search-results swift run DaymarkPreview
DAYMARK_SCENARIO=storage-warning   swift run DaymarkPreview
DAYMARK_SCENARIO=many-completed    swift run DaymarkPreview
DAYMARK_SCENARIO=completed-collapsed swift run DaymarkPreview
DAYMARK_SCENARIO=completed-hover   swift run DaymarkPreview
DAYMARK_SCENARIO=move-to-date      swift run DaymarkPreview
DAYMARK_SCENARIO=quick-add-calendar swift run DaymarkPreview
DAYMARK_SCENARIO=long-task-details swift run DaymarkPreview
DAYMARK_SCENARIO=task-row-hover     swift run DaymarkPreview
DAYMARK_SCENARIO=search-results    swift run DaymarkPreview
```

`make dist` validates the source-controlled version/build number in `Resources/Info.plist`
and fails immediately if tests, build, signing, signature verification, ZIP, or checksum fails.
For version `2.0.4` it produces `Daymark-v2.0.4.zip` and `Daymark-v2.0.4.zip.sha256`.

To quit the menu bar app: open the panel → ⋯ → Quit Daymark (⌘Q).

## Keyboard

| Shortcut | Action            |
| -------- | ----------------- |
| Return   | Add task          |
| ⌘[ / ⌘]  | Previous/next day |
| ⌘F       | Search            |
| ⌥Space   | Global Quick Add  |
| ⌘Q       | Quit              |

## Contributing

Contributions welcome — see [CONTRIBUTING.md](CONTRIBUTING.md). The app is intentionally
dependency-free; keep logic in `DaymarkKit` and add a check in `DaymarkCheck` (`make test`).

## License

[MIT](LICENSE) © 2026 Shakeeb.

## Data compatibility

Daymark automatically migrates an unversioned legacy array to schema v2 and preserves the exact
old document in `todos.json.bak` before replacing it. Calendar days are then stored as
`year/month/day`, so changing time zone no longer moves a task to an adjacent date. Because the
1.0 format did not store its original time-zone identifier, migrate before changing time zone
when upgrading an old database if preserving that legacy interpretation is important.
