// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Daymark",
    platforms: [.macOS(.v14)],
    targets: [
        // Pure logic + persistence — no UI, fully unit-testable headlessly.
        .target(
            name: "DaymarkKit"
        ),
        // SwiftUI views, shared by the menu bar app and the preview harness.
        .target(
            name: "DaymarkUI",
            dependencies: ["DaymarkKit"]
        ),
        // The menu bar app (SwiftUI MenuBarExtra). @main lives here.
        .executableTarget(
            name: "Daymark",
            dependencies: ["DaymarkKit", "DaymarkUI"]
        ),
        // Renders TodoPanelView in a normal window with seeded data, so the UI can be
        // launched and screenshotted for visual verification. Run: `swift run DaymarkPreview`.
        .executableTarget(
            name: "DaymarkPreview",
            dependencies: ["DaymarkKit", "DaymarkUI"]
        ),
        // Headless logic test runner (no XCTest in Command Line Tools).
        // Run with `swift run DaymarkCheck` (exits non-zero on failure).
        .executableTarget(
            name: "DaymarkCheck",
            dependencies: ["DaymarkKit"]
        ),
    ]
)
