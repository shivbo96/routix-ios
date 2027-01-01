// swift-tools-version: 5.7
// Swift Package Manager only reads the manifest at the top of a repository,
// so this one points at the sources under RoutixSDK/.
import PackageDescription

let package = Package(
    name: "RoutixSDK",
    platforms: [
        .iOS(.v13)
    ],
    products: [
        .library(
            name: "RoutixSDK",
            targets: ["RoutixSDK"]
        )
    ],
    targets: [
        .target(
            name: "RoutixSDK",
            path: "RoutixSDK/Sources/RoutixSDK",
            resources: [.process("PrivacyInfo.xcprivacy")]
        )
    ]
)
