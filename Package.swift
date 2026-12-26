// swift-tools-version: 6.0
import PackageDescription

let package = Package(
	name: "wtfjh",
	platforms: [.macOS(.v14)],
	products: [.executable(name: "wtfjh", targets: ["wtfjh"])],
	targets: [
		.target(name: "WTFJHCore"),
		.executableTarget(name: "wtfjh", dependencies: ["WTFJHCore"]),
		.testTarget(name: "WTFJHCoreTests", dependencies: ["WTFJHCore"]),
	]
)
