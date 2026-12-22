// swift-tools-version: 6.3

import PackageDescription

let package = Package(
    name: "AgenticHost",
    platforms: [
        .macOS(.v13),
    ],
    products: [
        .library(
            name: "AgenticHost",
            targets: [
                "AgenticHost",
            ]
        ),
        .library(
            name: "AgenticCommandLine",
            targets: [
                "AgenticCommandLine",
            ]
        ),
        .library(
            name: "AgenticConversation",
            targets: [
                "AgenticConversation",
            ]
        ),
        .library(
            name: "AgenticTUI",
            targets: [
                "AgenticTUI",
            ]
        ),
        .library(
            name: "AgenticMacUI",
            targets: [
                "AgenticMacUI",
            ]
        ),
    ],
    dependencies: [
        .package(
            url: "https://github.com/swift-agentic/Agentic.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-agentic/AgenticRuntime.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Workspace.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Writers.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Readers.git",
            branch: "master"
        ),
        .package(url: "https://github.com/swift-lco/Path.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/Difference.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/Selection.git", branch: "master"),
        .package(url: "https://github.com/swift-lco/Sensitivity.git", branch: "master"),
        .package(
            url: "https://github.com/swift-agentic/AgenticInterfaces.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/IO.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-agentic/AgenticIO.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Primitives.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Arguments.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Clipboard.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-dsl/DSL.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Errors.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Version.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Terminal.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Surface.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Schema.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Macros.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-lco/Reporting.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-dsl/ICS.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-langs/Parsers.git",
            branch: "master"
        ),
        .package(
            url: "https://github.com/swift-agentic/MCP.git",
            branch: "master"
        ),
    ],
    targets: [
        .target(
            name: "AgenticHost",
            dependencies: [
                .product(
                    name: "AgenticContextWindow",
                    package: "Agentic"
                ),
                .product(
                    name: "AgenticSessions",
                    package: "Agentic"
                ),
                .product(
                    name: "AgenticIntents",
                    package: "Agentic"
                ),
                .product(
                    name: "Agentic",
                    package: "Agentic"
                ),
                .product(
                    name: "AgenticModels",
                    package: "Agentic"
                ),
                .product(
                    name: "AgenticRuntime",
                    package: "AgenticRuntime"
                ),
                .product(name: "AgenticConfiguration", package: "Agentic"),
                .product(
                    name: "Primitives",
                    package: "Primitives"
                ),
                .product(name: "Schema", package: "Schema"),
                .product(name: "Macros", package: "Macros"),
                .product(name: "AgenticPresentation", package: "AgenticInterfaces"),
                .product(
                    name: "AgenticIO",
                    package: "AgenticIO"
                ),
                .product(
                    name: "Workspace",
                    package: "Workspace"
                ),
                .product(
                    name: "Writers",
                    package: "Writers"
                ),
                .product(name: "Path", package: "Path"),
                .product(name: "PathParsing", package: "Path"),
                .product(name: "Selection", package: "Selection"),
                .product(name: "MCP", package: "MCP"),
                .product(name: "JSONRPC", package: "MCP"),
                .product(name: "Difference", package: "Difference"),
            ]
        ),
        .target(
            name: "AgenticCommandLine",
            dependencies: [
                .product(name: "MCP", package: "MCP"),
                .product(name: "JSONRPC", package: "MCP"),
                .product(
                    name: "AgenticIntents",
                    package: "Agentic"
                ),
                .product(
                    name: "AgenticSessions",
                    package: "Agentic"
                ),
                "AgenticHost",
                .product(name: "AgenticLoa", package: "Agentic"),
                .product(name: "Readers", package: "Readers"),
                .product(name: "Writers", package: "Writers"),
                .product(
                    name: "Agentic",
                    package: "Agentic"
                ),
                .product(
                    name: "AgenticModels",
                    package: "Agentic"
                ),
                .product(
                    name: "AgenticRuntime",
                    package: "AgenticRuntime"
                ),
                .product(name: "AgenticConfiguration", package: "Agentic"),
                .product(name: "AgenticSensitivity", package: "Agentic"),
                .product(
                    name: "Workspace",
                    package: "Workspace"
                ),
                .product(
                    name: "AgenticInterfaces",
                    package: "AgenticInterfaces"
                ),
                .product(name: "AgenticPresentation", package: "AgenticInterfaces"),
                .product(
                    name: "AgenticStandard",
                    package: "Agentic"
                ),
                .product(
                    name: "Primitives",
                    package: "Primitives"
                ),
                .product(
                    name: "Arguments",
                    package: "Arguments"
                ),
                .product(
                    name: "Clipboard",
                    package: "Clipboard"
                ),
                .product(
                    name: "DSL",
                    package: "DSL"
                ),
                .product(
                    name: "ErrorsDSL",
                    package: "Errors"
                ),
                .product(
                    name: "Terminal",
                    package: "Terminal"
                ),
                .product(
                    name: "TerminalStructuredContent",
                    package: "Terminal"
                ),
                .product(
                    name: "ParsersStructuredContent",
                    package: "Parsers"
                ),
            ]
        ),
        // The conversation engine every interface drives: session, run,
        // change and structured projections, commands, export. No terminal.
        .target(
            name: "AgenticConversation",
            dependencies: [
                "AgenticHost",
                .product(name: "Version", package: "Version"),
                .product(name: "Agentic", package: "Agentic"),
                .product(name: "AgenticModels", package: "Agentic"),
                .product(name: "AgenticStandard", package: "Agentic"),
                .product(name: "AgenticHarness", package: "Agentic"),
                .product(name: "AgenticConfiguration", package: "Agentic"),
                .product(name: "AgenticSensitivity", package: "Agentic"),
                .product(name: "AgenticContextWindow", package: "Agentic"),
                .product(name: "AgenticRuntime", package: "AgenticRuntime"),
                .product(name: "AgenticPresentation", package: "AgenticInterfaces"),
                .product(name: "Workspace", package: "Workspace"),
                .product(name: "Writers", package: "Writers"),
                .product(name: "IO", package: "IO"),
                .product(name: "Primitives", package: "Primitives"),
                .product(name: "DSL", package: "DSL"),
                .product(name: "ErrorsDSL", package: "Errors"),
                .product(name: "Reporting", package: "Reporting"),
                .product(name: "ICS", package: "ICS"),
            ],
            path: "Sources/AgenticConversation"
        ),
        .target(
            name: "AgenticTUI",
            dependencies: [
                "AgenticHost",
                "AgenticConversation",
                "AgenticCommandLine",
                .product(name: "Version", package: "Version"),
                .product(name: "Agentic", package: "Agentic"),
                .product(name: "AgenticModels", package: "Agentic"),
                .product(name: "AgenticStandard", package: "Agentic"),
                .product(name: "AgenticHarness", package: "Agentic"),
                .product(name: "AgenticRuntime", package: "AgenticRuntime"),
                .product(name: "AgenticConfiguration", package: "Agentic"),
                .product(name: "AgenticSensitivity", package: "Agentic"),
                .product(name: "Sensitivity", package: "Sensitivity"),
                .product(name: "AgenticInterfaces", package: "AgenticInterfaces"),
                .product(name: "AgenticPresentation", package: "AgenticInterfaces"),
                .product(name: "Workspace", package: "Workspace"),
                .product(name: "Writers", package: "Writers"),
                .product(name: "Readers", package: "Readers"),
                .product(name: "IO", package: "IO"),
                .product(name: "Primitives", package: "Primitives"),
                .product(name: "Arguments", package: "Arguments"),
                .product(name: "Clipboard", package: "Clipboard"),
                .product(name: "DSL", package: "DSL"),
                .product(name: "ErrorsDSL", package: "Errors"),
                .product(name: "Terminal", package: "Terminal"),
                .product(name: "Reporting", package: "Reporting"),
                .product(name: "ICS", package: "ICS"),
                .product(name: "Surface", package: "Surface"),
            ],
            path: "Sources/AgenticTUI"
        ),
        .target(
            name: "AgenticMacUI",
            dependencies: [
                "AgenticHost",
                "AgenticConversation",
                .product(name: "AgenticPresentation", package: "AgenticInterfaces"),
                .product(name: "DifferenceSwiftUI", package: "Difference"),
                .product(name: "Surface", package: "Surface"),
                .product(name: "SurfaceSwiftUI", package: "Surface"),
                .product(name: "Agentic", package: "Agentic"),
                .product(name: "AgenticRuntime", package: "AgenticRuntime"),
                .product(name: "AgenticConfiguration", package: "Agentic"),
                .product(name: "Writers", package: "Writers"),
            ],
            path: "Sources/AgenticMacUI"
        ),
    ],
    swiftLanguageModes: [
        .v6,
    ]
)

for target in package.targets {
    switch target.type {
    case .regular, .executable, .test, .macro:
        var settings = target.swiftSettings ?? []

        settings.append(
            .treatAllWarnings(as: .error)
        )

        settings.append(
            .unsafeFlags(
                [
                    "-continue-building-after-errors"
                ]
            )
        )

        target.swiftSettings = settings

    case .plugin, .system, .binary:
        break

    @unknown default:
        break
    }
}
