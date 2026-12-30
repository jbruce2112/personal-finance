// swift-tools-version: 5.9
// Only for testing the shared code without Xcode or a Mac: `swift test`. The app itself is Finance.xcodeproj.
import PackageDescription

let package = Package(
    name: "FinanceCore",
    platforms: [.macOS(.v14), .iOS(.v17)],
    targets: [
        .target(name: "FinanceCore", path: "Finance/Core"),
        .testTarget(name: "FinanceCoreTests", dependencies: ["FinanceCore"], path: "CoreTests"),
    ]
)
