// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

// Deliberately a plain (non-@testable) import: this file only compiles if
// everything a host app needs is public. It mirrors how a camera-based
// detector wires the pipeline together.
import XCTest
import Combine
import CameraHeartRate

private struct Frame: SignalSample, PeakAware, InterpolationAware {
  let timeMs: Double
  let value: Double
  var isInterpolated: Bool
  var isPeak = false

  mutating func setPeak() { isPeak = true }
}

final class PublicAPITests: XCTestCase {
  private let fps = 30.0

  /// ~1 Hz pulse-like signal sampled at 30 fps.
  private func syntheticFrames(seconds: Double) -> [FrameInfo] {
    let count = Int(seconds * fps)
    return (0..<count).map { i in
      let ms = Double(i) * 1000 / fps
      let phase = (ms.truncatingRemainder(dividingBy: 1000)) / 1000
      let red = 0.6 + 0.2 * abs(0.5 - phase)
      return FrameInfo(
        colorStat: ColorStat(
          rgb: RGBA(red: red, green: 0.05, blue: 0.05, alpha: 1),
          minR: 180, maxR: 230, minG: 0, maxG: 20, minB: 0, maxB: 20, minV: 60, maxV: 90
        ),
        timeMs: ms
      )
    }
  }

  private func makeInterpolator() -> SampleInterpolator<Frame, CubicSplineInterpolator> {
    SampleInterpolator(
      interpolator: CubicSplineInterpolator(boundary: .natural),
      create: { x, y in Frame(timeMs: x, value: y, isInterpolated: true) }
    )
  }

  func testRealTimePipelineCompilesAndRuns() throws {
    let frames = syntheticFrames(seconds: 10)
    let added = 1
    let effectiveFPS = fps * Double(1 + added)
    let minFrames = Int(effectiveFPS * (minimumHeartBeatDurationMs / 1000))
    let maxFrames = Int(effectiveFPS * (maximumHeartBeatDurationMs / 1000))

    // Live wiring: camera frames arrive on a subject; the peak-marked signal is shared between
    // the display and the quality feedback.
    let camera = PassthroughSubject<FrameInfo, Error>()
    let signal = camera
      .map { Frame(timeMs: $0.timeMs, value: $0.colorStat.rgb.red, isInterpolated: false) }
      .interpolating(adding: added, interpolator: makeInterpolator())
      .markPeaksAndTransform(
        minimumPeriod: minFrames, maximumPeriod: maxFrames,
        strategy: getBestStrategy(samplingHz: effectiveFPS)
      )
      .share()
      .eraseToAnyPublisher()
    let quality = realTimeQuality(
      signal: signal, signalFPS: effectiveFPS,
      frameInfo: camera.eraseToAnyPublisher(), frameInfoFPS: fps
    )

    var points = [DerivedSample<Frame>]()
    var readings = [(suggestion: String, quality: Double)]()
    let display = signal.sink(receiveCompletion: { _ in }, receiveValue: { points.append($0) })
    let feedback = quality.sink(receiveCompletion: { _ in }, receiveValue: { readings.append(($0.0.rawValue, $0.1)) })
    frames.forEach(camera.send)
    camera.send(completion: .finished)
    display.cancel()
    feedback.cancel()

    XCTAssertFalse(points.isEmpty)
    XCTAssertTrue(points.contains { $0.isPeak }, "expected at least one detected peak")
    try skipKnownBug("realTimeQuality throttles onto the main queue, so feedback sent from it never arrives")
    XCTAssertFalse(readings.isEmpty, "expected quality feedback")
  }

  func testSummaryFromPublicAPI() throws {
    let points = syntheticFrames(seconds: 20).map {
      Frame(timeMs: $0.timeMs, value: $0.colorStat.rgb.red, isInterpolated: false)
    }
    let interpolator = makeInterpolator()
    points.forEach(interpolator.send)

    let dropped = [DroppedFrameInfo(timeMs: 5000), DroppedFrameInfo(timeMs: 5033)].publisher
      .setFailureType(to: Never.self)
    guard let (ranges, _) = asRanges(dropped, fps: fps).collectBlocking(timeout: .now() + 2),
          let droppedRanges = ranges else {
      return XCTFail("asRanges timed out")
    }

    let summary = summarize(
      points, dropped: droppedRanges, marks: [TimeMark(label: "mid", timeMs: 10_000)],
      FPS: fps, interpolator: interpolator, adding: 7, includeRawData: false
    )
    let segments = try XCTUnwrap(summary["segments"] as? [NSDictionary])
    XCTAssertEqual(segments.count, 2, "one segment either side of the time mark")
    let stats = try XCTUnwrap(segments[0]["stats"] as? NSDictionary)
    let bpm = try XCTUnwrap(stats["bpm"] as? Double)
    XCTAssertEqual(bpm, 60, accuracy: 3, "synthetic signal is 1 beat per second")
  }

  func testBandpassSmoothingFindsPulseUnderDriftAndNoise() throws {
    try skipKnownBug("PeakDetectionSmoothing.bandpass is not implemented (fatalError)")
    // 72 bpm pulse riding on a large, slow baseline drift plus high-frequency flicker,
    // which the band-pass must remove for the peaks to be found.
    let pulseHz = 1.2
    let frames = (0..<Int(30 * fps)).map { i -> Frame in
      let t = Double(i) / fps
      let pulse = sin(2 * .pi * pulseHz * t)
      let drift = 3 * sin(2 * .pi * 0.05 * t) + 0.5 * t
      let flicker = 0.3 * sin(2 * .pi * 12 * t)
      return Frame(timeMs: t * 1000, value: pulse + drift + flicker, isInterpolated: false)
    }
    let strategy = PeakDetectionStrategy(
      smoothing: .bandpass(samplingHz: fps, minimumHz: 0.5, maximumHz: 4, order: 2),
      detecting: .difference(threshold: 0)
    )
    let minFrames = Int(fps * (minimumHeartBeatDurationMs / 1000))
    let maxFrames = Int(fps * (maximumHeartBeatDurationMs / 1000))

    let marked = frames.markPeaks(minimumPeriod: minFrames, maximumPeriod: maxFrames, strategy: strategy)
    XCTAssertEqual(marked.count, frames.count, "smoothing must not drop or add points")

    // skip the first 5 s while the filter settles
    let peakMs = marked.filter { $0.isPeak && $0.timeMs >= 5000 }.map(\.timeMs)
    let intervals = zip(peakMs.dropFirst(), peakMs).map { $0 - $1 }
    XCTAssertGreaterThanOrEqual(intervals.count, 25, "expected a peak on nearly every beat")
    let expectedMs = 1000 / pulseHz
    for interval in intervals {
      XCTAssertEqual(interval, expectedMs, accuracy: 1000 / fps + 1, "beat-to-beat interval")
    }
  }

}
