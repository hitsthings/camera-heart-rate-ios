# CameraHeartRate

Signal processing for camera-based photoplethysmography (PPG): turn a stream of
per-frame colour readings from a fingertip over a phone camera into heart beats,
beat-to-beat (RR) intervals, heart rate, and heart-rate variability (RMSSD),
with a signal-quality score you can show the user in real time.

It was extracted from the In8 iOS app, where it runs on-device.

> **Not a medical device.** This library is provided for research, wellness and
> educational use. It has not been clinically validated and must not be used to
> diagnose, treat, or monitor any medical condition.

![A minute of a fingertip over an iPhone camera, played in real time: the raw per-frame signal, the filtered signal with each detected beat marked, the rolling signal quality, the heart rate, and a closing summary of 65 bpm with an RMSSD of 34 ms](docs/images/signal-animation.gif)

A minute of a fingertip over an iPhone camera, in real time ([MP4](docs/images/signal-animation.mp4),
[still](docs/images/live.png), [summary](docs/images/summary.png)). It was made with
[`Examples/SignalAnimation`](Examples/SignalAnimation), which runs any recording through
`HeartRateSession`.

## What's inside

| Area | Types / functions |
| --- | --- |
| Signal model | `SignalSample`, `DerivedSample`, `PeakAware`, `InterpolationAware`, `FrameInfo`, `ColorStat`, `RGBA` |
| Filtering | `ButterworthBandPass` / `ButterworthLowPass` / `ButterworthHighPass`, `LeadingDCRemoval`, applied with `Publisher.filtered(by:)`; wavelet band limiting (Symlet-4) through `PeakDetectionSmoothing.wavelet` |
| Interpolation | `CubicSplineInterpolator` (natural, incremental), `SampleInterpolator`, `Publisher.interpolating(adding:interpolator:)` |
| Peak detection | `markPeaks` / `markPeaksAndTransform` / `filterPeaks` with a `PeakDetectionStrategy` (sliding-max difference or robust z-score) |
| Real time | `Publisher.realTimeQuality(samplesPerSecond:frames:framesPerSecond:)` — rolling `QualityReading`: a quality score plus a `PlacementSuggestion` (`pressHarder`, `pressLighter`, `coverWholeLens`) |
| Session summary | `summarize` → `SessionSummary` — per-segment mean RR, BPM, RMSSD, quality and percentiles, split by `TimeMark`s |
| Streaming helpers | `SlidingStats`, `SlidingMax`, `windowing`, `collect(until:)`, `collectBlocking` |

| Capture | `HeartRateSession` (frames → signal, beats, quality, summary), `FrameSource`, `PixelFrame`, `ColorStatReducer` |

The `CameraHeartRate` library is built on Foundation and Combine only. The optional
`CameraHeartRateCapture` library adds AVFoundation sources: the camera (iOS) and video files.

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

## Quick start: the camera

Add the `CameraHeartRateCapture` product (it re-exports `CameraHeartRate`) and add
`NSCameraUsageDescription` to your app's Info.plist.

```swift
import Combine
import CameraHeartRateCapture

let session = HeartRateSession.camera()   // back camera, torch on, 30 fps
var subscriptions = Set<AnyCancellable>()

session.beats.receive(on: DispatchQueue.main)
  .sink(receiveCompletion: { _ in }, receiveValue: { beat in print(beat.bpm ?? 0) })
  .store(in: &subscriptions)
session.quality.receive(on: DispatchQueue.main)
  .sink(receiveCompletion: { _ in }, receiveValue: { print($0.suggestion, $0.quality) })
  .store(in: &subscriptions)
session.summary
  .sink(receiveCompletion: { _ in }, receiveValue: { summary in print(summary.segments.map(\.stats.bpm)) })
  .store(in: &subscriptions)

try session.start()        // asks for camera permission, warms up, then reads
// …
session.mark("exercise")   // split the summary here
// …
session.stop()             // ends the session; `summary` arrives
```

`CameraFrameSource.Configuration` chooses the lens preference, frame rate, torch level, and whether
exposure, white balance and focus lock after the warm-up. `HeartRateSession.video(url:paced:)` reads a
recording instead, which also works in the simulator.

## Bring your own frames

Anything that publishes timed frames can drive a session: conform it to `FrameSource`.

```swift
struct MySource: FrameSource {
  let framesPerSecond = 30.0
  func frames() -> AnyPublisher<FrameEvent<MyImage>, Error> { … } // .frame(image, seconds:) / .dropped(seconds:)
}
```

If your frames are packed 4-byte pixels, conform them to `PixelFrame` and the session reduces them
with a `ColorStatReducer` (choose a `SamplingRegion` and sampling grid). Otherwise pass your own
reduction: `HeartRateSession(source: MySource(), reduce: { image in myColorStat(image) })`.

## Lower level

```swift
import Combine
import CameraHeartRate

struct Frame: SignalSample, PeakAware, InterpolationAware {
  let timeMs: Double       // milliseconds since the session started
  let value: Double        // signal value, e.g. mean red channel
  var isInterpolated = false
  var isPeak = false
  mutating func setPeak() { isPeak = true }
}

let fps = 30.0
// may be fresh, or the one a real-time `interpolating` pipeline already filled
let interpolator = SampleInterpolator(
  interpolator: CubicSplineInterpolator(boundary: .natural),
  create: { timeMs, value in Frame(timeMs: timeMs, value: value, isInterpolated: true) }
)

let summary = summarize(
  frames, dropped: [], marks: [],
  framesPerSecond: fps, interpolator: interpolator, adding: 7, includeRawData: false
)
// summary.segments[0].stats → bpm, rmssdMs, quality, …
// JSONEncoder().encode(summary) or summary.jsonObject() → the same JSON the app has always stored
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
