// swift-tools-version: 5.9
import PackageDescription

// Everything that decides something, and nothing that draws or stores it. No
// Apple-only framework is imported here, so the rules are testable on their own.
let package = Package(
    name: "BeautyAlarmCore",
    platforms: [.iOS(.v17), .watchOS(.v10), .macOS(.v14)],
    products: [.library(name: "BeautyAlarmCore", targets: ["BeautyAlarmCore"])],
    targets: [
        .target(name: "BeautyAlarmCore"),
        .testTarget(name: "BeautyAlarmCoreTests", dependencies: ["BeautyAlarmCore"]),
    ]
)
