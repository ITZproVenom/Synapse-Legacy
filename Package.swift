// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "SynapseCore", platforms: [.iOS(.v17), .macOS(.v13)], products: [.library(name: "SynapseCore", targets: ["SynapseCore"])], targets: [.target(name: "SynapseCore"), .testTarget(name: "SynapseCoreTests", dependencies: ["SynapseCore"])])
