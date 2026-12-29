// swift-tools-version: 6.0
import PackageDescription

// All of the app's code lives in this package; the Xcode app target is a thin
// shell around `LivermoreUI`. That keeps every line compilable and testable
// with `swift build` / `swift test`, with or without Xcode.
let package = Package(
    name: "LivermoreKit",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "LivermoreKit", targets: ["LivermoreKit"]),
        .library(name: "LivermoreUI", targets: ["LivermoreUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-openapi-generator", from: "1.6.0"),
        .package(url: "https://github.com/apple/swift-openapi-runtime", from: "1.7.0"),
        .package(url: "https://github.com/apple/swift-openapi-urlsession", from: "1.0.2"),
        .package(url: "https://github.com/apple/swift-http-types", from: "1.0.0"),
    ],
    targets: [
        // Generated from the backend's own OpenAPI schema (openapi.json), so a
        // renamed or retyped field is a compile error here, not a runtime one.
        .target(
            name: "LivermoreAPI",
            dependencies: [
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
            ],
            plugins: [.plugin(name: "OpenAPIGenerator", package: "swift-openapi-generator")]
        ),
        .target(
            name: "LivermoreKit",
            dependencies: [
                "LivermoreAPI",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "OpenAPIURLSession", package: "swift-openapi-urlsession"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ],
            // The website's strategy templates, exported by scripts/gen_templates.mjs.
            // The second is sample data for the debug build's demo account.
            resources: [
                .process("Builder/templates.json"), .process("Demo/filings-nvda.json"), .process("Demo/filings-cost.json"),
                .process("Demo/rule-test-nvda.json"), .process("Demo/filings-crm.json"),
                .process("Demo/signal-scan-ibm.json"), .process("Demo/signal-scan-ibm-quiet.json"),
                .process("Demo/signal-scan-ibm-young.json"),
                .process("Demo/option-chains-nvda.json"), .process("Demo/classic-rules-nvda.json"),
                .process("Demo/classic-rules-nvda-10y.json"),
            ]
        ),
        .target(name: "LivermoreUI", dependencies: ["LivermoreKit", "LivermoreAPI"]),
        .testTarget(
            name: "LivermoreKitTests",
            dependencies: [
                "LivermoreKit",
                "LivermoreAPI",
                .product(name: "OpenAPIRuntime", package: "swift-openapi-runtime"),
                .product(name: "HTTPTypes", package: "swift-http-types"),
            ],
            // Read from their path by the tests, and by the backend's
            // tests: the signal parity files are shared, not bundled.
            exclude: ["Fixtures"]
        ),
    ]
)
