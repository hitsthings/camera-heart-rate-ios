# CameraHeartRate

Signal processing for camera-based photoplethysmography (PPG): turn a stream of
per-frame colour readings from a fingertip over a phone camera into heart beats,
beat-to-beat (RR) intervals, heart rate, and heart-rate variability (RMSSD),
with a signal-quality score you can show the user in real time.

It was extracted from the In8 iOS app, where it runs on-device.

> **Not a medical device.** This library is provided for research, wellness and
> educational use. It has not been clinically validated and must not be used to
> diagnose, treat, or monitor any medical condition.

## What's inside

| Area | Types / functions |
| --- | --- |
| Signal model | `Point2D`, `SourcedPoint2D`, `PeakAware`, `InterpolationAware`, `FrameInfo`, `ColorStat`, `RGBA` |
| Filtering | `ButterworthBandPass` / `ButterworthLowPass` / `ButterworthHighPass`, `LeadingDCRemoval`, `waveletRebuild` (stationary wavelet band limiting; Symlet-4, Haar) |
| Interpolation | `CubicSplineInterpolator` (natural, incremental), `PointInterpolator`, `Publisher.interpolating(adding:interpolator:)` |
| Peak detection | `markPeaks` / `markPeaksAndTransform` / `filterPeaks` with a `PeakDetectionStrategy` (sliding-max difference or robust z-score) |
| Beat analysis | `SegmentIntervals`, `determineSegmentQuality`, `RunningApproximatePercentiles` |
| Real time | `realTimeQuality` — rolling quality score plus a `DetectorSuggestion` (`pressHarder`, `pressLighter`, `coverWholeCamera`) |
| Session summary | `summarize` — per-segment mean RR, BPM, RMSSD, quality and percentiles, split by `TimeMark`s |
| Streaming helpers | `SlidingStats`, `SlidingMax`, `windowing`, `collect(until:)`, `collectBlocking` |

Everything is built on Foundation and Combine; there is no dependency on
AVFoundation or UIKit, so you supply frames from whatever capture pipeline you have.

## Requirements

- Swift 5.9+
- iOS 13+ / macOS 10.15+ (Combine)

## Installation

Swift Package Manager:

```swift
dependencies: [
  .package(url: "https://github.com/hitsthings/camera-heart-rate-ios.git", from: "0.1.0"),
],
targets: [
  .target(name: "MyApp", dependencies: [.product(name: "CameraHeartRate", package: "camera-heart-rate-ios")]),
]
```

## Usage

```swift
import Combine
import CameraHeartRate

struct Frame: Point2D, PeakAware, InterpolationAware {
  let x: Double            // milliseconds since the session started
  let y: Double            // signal value, e.g. mean red channel
  var isInterpolated = false
  var isPeak = false
  mutating func setPeak() { isPeak = true }
}

let fps = 30.0
// may be fresh, or the one a real-time `interpolating` pipeline already filled
let interpolator = PointInterpolator(
  interpolator: CubicSplineInterpolator(boundary: .natural),
  create: { x, y in Frame(x: x, y: y, isInterpolated: true) }
)

let summary = summarize(
  frames, dropped: [], marks: [],
  FPS: fps, interpolator: interpolator, adding: 7, includeRawData: false
)
// summary["segments"][0]["stats"] → ["bpm": …, "rmssd": …, "quality": …, …]
```

See [`Tests/CameraHeartRateTests/PublicAPITests.swift`](Tests/CameraHeartRateTests/PublicAPITests.swift)
for a complete real-time pipeline. Share the peak-marked signal (`.share()`) when more than one
subscriber uses it, such as a display and `realTimeQuality`: each subscription to a pipeline
publisher runs the whole pipeline again. `realTimeQuality` delivers on the queue its inputs arrive
on; add `.receive(on: DispatchQueue.main)` before updating UI.

## Development

```sh
swift build
swift test
```

## Contributing

Contributions are welcome — please read [CONTRIBUTING.md](CONTRIBUTING.md) and our
[Code of Conduct](CODE_OF_CONDUCT.md). Report security issues privately as described
in [SECURITY.md](SECURITY.md).

## License

Apache License 2.0 — see [LICENSE](LICENSE) and [NOTICE](NOTICE).
