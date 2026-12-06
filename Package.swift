// swift-tools-version:5.9
import PackageDescription

let package = Package(
  name: "CameraHeartRate",
  platforms: [
    .iOS(.v13),
    .macOS(.v10_15),
  ],
  products: [
    // Signal processing and the frame-to-heartbeat pipeline. Foundation and Combine only.
    .library(name: "CameraHeartRate", targets: ["CameraHeartRate"]),
    // Frame sources built on AVFoundation: the camera (iOS) and video files. Re-exports CameraHeartRate.
    .library(name: "CameraHeartRateCapture", targets: ["CameraHeartRateCapture"]),
  ],
  targets: [
    .target(name: "CameraHeartRate"),
    .target(name: "CameraHeartRateCapture", dependencies: ["CameraHeartRate"]),
    .testTarget(name: "CameraHeartRateTests", dependencies: ["CameraHeartRate"]),
    .testTarget(name: "CameraHeartRateCaptureTests", dependencies: ["CameraHeartRateCapture"]),
  ]
)
