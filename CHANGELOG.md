# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/). Until 1.0.0, minor versions may
contain breaking API changes.

## [Unreleased]

### Added
- `Examples/SignalAnimation`: a command-line tool that renders a recording's raw signal, filtered
  signal with detected beats, quality, heart rate and summary (BPM and HRV) as a GIF, video or PNG,
  with a one-minute fingertip recording to run it on. The README shows its output.

### Changed
- Stream functions are publisher operators, so pipelines read top to bottom:
  `signal.realTimeQuality(samplesPerSecond:frames:framesPerSecond:)` (was
  `realTimeQuality(signal:signalFPS:frameInfo:frameInfoFPS:)`) publishes `QualityReading`s instead of
  `(suggestion, quality)` tuples; `dropped.droppedFrameRanges(framesPerSecond:)` replaces
  `asRanges(_:fps:)`; and `samples.filtered(by: filter)` replaces `filter.apply(samples)`.
- Names say what things are:
  - `ColorStat` holds the frame's `mean` colour (was `rgb`) and the `red`, `green`, `blue` and
    `brightness` pixel ranges as `ClosedRange<UInt8>` (were `minR`/`maxR` … `minV`/`maxV`), so an
    inverted range can no longer be constructed.
  - `DetectorSuggestion` is `PlacementSuggestion`, a plain `String` enum, and `coverWholeCamera` is
    `coverWholeLens`.
  - The Butterworth filters take `sections:` (was `numSections:`), and the band-pass `lowHz:` and
    `highHz:` (were `bottomHz:` and `topHz:`); `PeakDetectionSmoothing.bandpass` takes the same
    `lowHz:`, `highHz:` and `sections:` (were `minimumHz:`, `maximumHz:` and `order:`, which was the
    section count, not the filter order).
  - `getBestStrategy(samplingHz:)` is `PeakDetectionStrategy.best(samplingHz:)`, and `summarize` takes
    `framesPerSecond:` and `strategy:` (were `FPS:` and `getStrategy:`).
- The public API is limited to what an app uses: the session, frame sources, filters, peak detection,
  interpolation, real-time quality and the summary. Internal plumbing is no longer public: the
  windowing and batching publishers (`windowing*`, `fullWindows`, `delayBy`, `WindowingArray`,
  `BatchingPublisher`, `collect(until:)`, `collectBlocking`, `AppendingPublisher`), the statistics
  helpers (`mean`, `stdDev`, `SlidingStats`, `SlidingMean`, `SlidingMax`, regressions,
  `RunningApproximatePercentiles`, `SignificantChangeDetector`), interval and segment analysis
  (`SegmentIntervals`, `SegmentPoints`, `SegmentPeaks`, `MarkedSegment`, `determineSegmentQuality`,
  `QualityInfo`, `RunningIntervalStats`) and the wavelet internals (`Wavelet`, `waveletRebuild`).
- The session summary is a typed `SessionSummary` (`segments` of `Segment` with `startMark`,
  `endMark`, `durationMs` and `Stats`; `rawData`; `droppedRanges`) instead of an `NSDictionary`.
  `summarize` returns it and `HeartRateSession.summary` publishes it. It is `Codable` and encodes
  to the same JSON as before; `jsonObject()` gives that JSON as Foundation objects. `Stats` names
  its fields with their units: `intervalCount`, `meanIntervalMs`, `medianIntervalMs`,
  `p10IntervalMs`, `p90IntervalMs`, `quality`, `rmssdMs`, `bpm`.
- `TimeMark` and `DroppedFrameRange` are `Codable` and `Equatable` (their `toDict()` is gone), and
  `DroppedFrameRange` is a struct rather than an `NSObject` subclass.
- Signal samples are named for what they hold: `Point2D` is now `SignalSample` with `timeMs` and
  `value` (was `x` and `y`, plus the `ms` and `signal` aliases, which are gone).
  `SourcedPoint2D` is now `DerivedSample`, whose `map(x:y:)` is `with(timeMs:value:)`;
  `PointInterpolator` is `SampleInterpolator`, `PeakAwarePoint` is `PeakAwareSample`, and
  `toVariables()` is `timesAndValues()`, returning `(timesMs:, values:)`.
- Every time in the API carries its unit in its name: `SignalPoint.timeMs`, `Beat.timeMs`,
  `TimeMark.timeMs`, `FrameInfo.timeMs`, `DroppedFrameInfo.timeMs` (were `ms`), and
  `HeartRateSession.mark(_:atTimeMs:)`.
- `DroppedFrameRange` holds `startMs`, `endMs` and `durationMs` in milliseconds, like the rest of the
  API (it held unlabelled seconds). The summary's JSON still reports `start` and `end` in seconds.

### Added
- Frame capture, extracted from the In8 app and made abstract:
  - `HeartRateSession` runs the whole pipeline from frames to beats: real-time `signal`, `beats`
    with instantaneous BPM, `quality` readings, and a `summary` when the session ends, with
    `start()`, `stop()` and `mark(_:)`. It reads any `FrameSource`.
  - `FrameSource` / `FrameEvent`: anything that publishes timed frames and dropped frames.
  - `PixelFrame` (packed BGRA, RGBA or ARGB memory) and `PixelImage`; `ColorStatReducer` reduces a
    frame to a `ColorStat` over a `SamplingRegion` on a capped sampling grid. Sources whose frames are
    not pixels can supply their own reduction.
  - New `CameraHeartRateCapture` library (AVFoundation): `HeartRateSession.camera()` finds the back
    camera, lights the torch and starts reading (iOS); `CameraFrameSource` for configuration;
    `VideoFileFrameSource` / `HeartRateSession.video(url:)` for recordings, optionally paced to real
    time; `CVPixelBuffer` conforms to `PixelFrame`.
- `ButterworthLowPass`, `ButterworthHighPass` and `ButterworthBandPass` filters,
  a new implementation as cascaded bilinear-transform biquads. The low- and high-pass
  are exactly −3 dB at their cutoffs (a narrow band-pass is slightly lower at its edges).
  `PeakDetectionSmoothing.bandpass` uses the band-pass filter (after removing the
  leading DC offset), as the In8 app did. An edge with nothing to filter (low-pass at or
  above Nyquist, high-pass at or below 0 Hz, no sections) passes the signal through.
- Test coverage of the library raised from 59% to 94% of lines. Tests that pin down known bugs
  are written against the correct behaviour and skipped while `mainHasKnownBugs` (in
  `Tests/CameraHeartRateTests/KnownBugs.swift`) is `true`; set it to `false` once the fixes land.
- Initial extraction of the PPG signal-processing pipeline from the In8 iOS app
  as a standalone Swift package, with a public API.
- `PublicAPITests` covering the end-to-end pipeline through the public API only.

### Fixed
- Frame reduction read only the first pixel of every row after the first: the app's inner loop
  stepped by `rowBytes + pixelSize * wStride` instead of `pixelSize * wStride`.
- `realTimeQuality` reported the *least* common finger-placement suggestion of each second
  (`max(by:)` was given `>=`); it now reports the most common, with ties going to no suggestion.
- `realTimeQuality` no longer throttles onto the main queue, which collapsed recorded input to a
  single reading and deadlocked `collectBlocking` on the main thread. Values arrive on the inputs'
  queue; use `receive(on:)` for UI.
- Pipeline publishers (`markPeaks`, `markPeaksAndTransform`, `realTimeQuality`, `asRanges`,
  `windowing`, `collect(until:)`, `SlidingMax.apply`, `waveletRebuild`) now keep their state per
  subscription; a second subscription used to inherit stale filter and detector state.
- `asRanges` / `collect(until:)` dropped the final batch, so the last (or only) burst of dropped
  frames was never reported.
- Session summary: `mean` and `bpm` were NaN (not valid JSON) for a segment with no good intervals.
- A flat or clipped signal produced phantom beats every few hundred ms (equal values in
  `SlidingMax`, NaN standard deviation in `SlidingStats`); each flat stretch now yields at most one peak.
- Heart rates above ~120 bpm were reported at half their value: the minimum beat interval is now
  60000/220 ms (220 bpm) instead of 500 ms.
- `interpolating(adding:)` crashed for `adding: 0` and for streams of one or two points.
- `CubicSplineInterpolator` ignores repeated, out-of-order and non-finite points instead of turning
  every later value into NaN (release builds), so one interpolator can be shared across
  subscriptions and with `summarize`, which now also works with a fresh interpolator.
- `windowing(publisher:size:)` emitted the final window twice; moving-average and
  significant-change detection dropped the first and last half-window of points. Every strategy
  now emits each input point exactly once.
- `.wavelet` smoothing emitted about a quarter of the points with meaningless values; it is now a
  stationary (à trous) wavelet band-limiter with one output per input.
- `.difference(threshold:)` asserted the threshold was 0; a positive threshold now requires each
  peak to rise that far above the lowest point within the minimum period.
- `RunningApproximatePercentiles` reported the bucket above the true percentile, never reached the
  top buckets, and never returned nil without data (so the real-time "no peaks" case never fired).
- `segmentByTimeMarks` dropped or mislabelled segments after the last detected peak and ignored
  marks when no peaks were found.
- `stdDev(_:mean:)` returned the variance, which also made `linearRegression`'s slope wrong.
- `delayBy` always crashed (an impossible cast).
- `AppendingPublisher` ignored downstream demand (crashing `for await` over a peak detector).
- `collectBlocking` could not cancel a synchronous upstream on timeout, and the array peak helpers
  turned a slow run into a `fatalError`; they now run synchronously without a timeout.
- `detectorSuggestion` trapped on a `ColorStat` whose min exceeds its max.
- Quality's big-side soft limit used p10 where p90 was intended, rejecting genuine long beats in
  highly variable rhythms.
- Finger-placement suggestions: the "white flash" (press harder) and "strong
  red" (press lighter) checks compared 0–1 colour averages against 0–255
  thresholds, so they could never trigger. Thresholds are now 150/255 and 200/255.
- Dropped-frame ranges ended 1/fps *milliseconds* after the last dropped frame
  instead of one frame duration (1000/fps ms), so each range was about one
  frame too short and a single dropped frame had almost zero duration.

### Changed
- `.significantChange` is documented as finding the high point before each sharp fall (raw
  camera brightness); it finds nothing on an inverted signal whose beats rise sharply.
- `BatchingPublisher` no longer multicasts; its `upstreamSubject`, `downstreamPublisher`,
  `subscriberCount` and `cancel` properties are gone.
- `movingAverage(window:)` accepts even window sizes.
- `WindowingArray`'s subscript uses a plain getter instead of a `_read`
  coroutine, working around a Swift 6.4 compiler crash.
