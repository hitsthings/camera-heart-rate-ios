// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "CameraHeartRate",
  platforms: [
    .iOS(.v13),
    .macOS(.v10_15),
  ],
  products: [
    .library(name: "CameraHeartRate", targets: ["CameraHeartRate"]),
  ],
  targets: [
    .target(name: "CameraHeartRate"),
    .testTarget(name: "CameraHeartRateTests", dependencies: ["CameraHeartRate"]),
  ]
)
