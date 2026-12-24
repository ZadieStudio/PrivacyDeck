// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "PrivacyDeck",
    platforms: [.macOS(.v14)],
    targets: [
        .target(
            name: "PDSqlite",
            path: "Sources/PDSqlite",
            publicHeadersPath: "include",
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
        .executableTarget(
            name: "PrivacyDeck",
            dependencies: ["PDSqlite"],
            path: "Sources/PrivacyDeck",
            resources: [
                .copy("Resources/catalog.json"),
                .copy("Resources/builtin-profiles.json"),
                .copy("Resources/wizard.json"),
                .copy("Resources/native.json"),
                .copy("Resources/knowledge-graph.py"),
            ],
            linkerSettings: [.linkedLibrary("sqlite3")]
        ),
    ]
)
