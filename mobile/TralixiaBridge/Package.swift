// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "TralixiaBridge",
    platforms: [.iOS(.v16)],
    products: [.library(name: "TralixiaBridge", targets: ["TralixiaBridge"])],
    targets: [
        .target(name: "TralixiaBridge", path: "Sources"),
        .testTarget(name: "TralixiaBridgeTests", dependencies: ["TralixiaBridge"], path: "Tests")
    ]
)
