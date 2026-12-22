// swift-tools-version: 6.4
import PackageDescription

// LocalLM Chat — a chat app for local models on the Mac, built on the LocalLM SDK.
//
// Open LocalLMChat.xcodeproj to build and run in Xcode, or use packaging/build-and-sign.sh.
//
// The SDK comes in two parts:
//   - Core and Inference are prebuilt: the zips on the SDK release's GitHub release page
//     (https://github.com/ancientcomputing/locallm/releases). The checksum is each zip's SHA-256, so SwiftPM
//     refuses a file that isn't exactly the one released.
//   - Components (SwiftUI views), MCPAppsHost (MCP Apps in a chat) and Tools (Calendar, Reminders, Contacts,
//     Weather, Clock, Location) are open source (Apache 2.0), and a copy of their source is in SDK/, at the same
//     release.
//
// To move to another SDK release, change `sdkVersion` and the two checksums, and replace SDK/ with that release's
// source.

let sdkVersion = "3.1.0-RC"
let releaseURL = "https://github.com/ancientcomputing/locallm/releases/download/v\(sdkVersion)"

let sdk: [Target.Dependency] = [
    "LocalLMLabSDKCore",
    "LocalLMLabSDKInference",
    "LocalLMLabSDKComponents",
    "LocalLMLabSDKMCPAppsHost",
    "LocalLMLabSDKTools",
]

let package = Package(
    name: "LocalLMChat",
    platforms: [.macOS("27.0")],
    products: [
        // The SDK as one product, for the Xcode project (project.yml).
        .library(name: "LocalLMChatSDK", targets: ["LocalLMChatSDK"])
    ],
    targets: [
        .binaryTarget(
            name: "LocalLMLabSDKCore",
            url: "\(releaseURL)/LocalLMLabSDKCore-\(sdkVersion).xcframework.zip",
            checksum: "a6efd9676a5d380f3776ad2ae2efa708b961531572142c47cd614febd1851796"
        ),
        .binaryTarget(
            name: "LocalLMLabSDKInference",
            url: "\(releaseURL)/LocalLMLabSDKInference-\(sdkVersion).xcframework.zip",
            checksum: "5191773af8d418e3f09aeb12eacc964235547b887bc4f4ae55191800e3ba72d3"
        ),
        .target(name: "LocalLMLabSDKComponents", dependencies: ["LocalLMLabSDKCore"], path: "SDK/Components"),
        .target(name: "LocalLMLabSDKMCPAppsHost", dependencies: ["LocalLMLabSDKCore"], path: "SDK/MCPAppsHost"),
        .target(name: "LocalLMLabSDKTools", dependencies: ["LocalLMLabSDKCore"], path: "SDK/Tools"),
        .target(name: "LocalLMChatSDK", dependencies: sdk),
        .executableTarget(
            name: "LocalLMChat",
            dependencies: sdk,
            linkerSettings: [
                // Bare SwiftPM executables get no LC_RPATH; the binary frameworks sit next to the binary.
                .unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path"])
            ]
        ),
    ]
)
