// swift-tools-version:5.9
import PackageDescription

// Renders an animation of the pipeline at work on a fingertip recording: the raw per-frame signal,
// the filtered signal with each detected beat, the rolling quality score, the heart rate, and the
// session summary. Used to make the README's animation; see README.md here.
let package = Package(
  name: "SignalAnimation",
  platforms: [.macOS(.v13)],
  dependencies: [.package(path: "../..")],
  targets: [
    .executableTarget(
      name: "signal-animation",
      dependencies: [.product(name: "CameraHeartRateCapture", package: "camera-heart-rate-ios")]
    ),
  ]
)
