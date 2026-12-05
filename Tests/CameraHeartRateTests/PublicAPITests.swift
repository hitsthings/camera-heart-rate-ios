// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

// Deliberately a plain (non-@testable) import: this file only compiles if
// everything a host app needs is public. It mirrors how a camera-based
// detector wires the pipeline together.
import XCTest
import Combine
import CameraHeartRate

private struct Frame: Point2D, PeakAware, InterpolationAware {
  let x: Double
  let y: Double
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
        ms: ms
      )
    }
  }

  private func makeInterpolator() -> PointInterpolator<Frame, CubicSplineInterpolator> {
    PointInterpolator(
      interpolator: CubicSplineInterpolator(boundary: .natural),
      create: { x, y in Frame(x: x, y: y, isInterpolated: true) }
    )
  }

  func testRealTimePipelineCompilesAndRuns() throws {
    let frames = syntheticFrames(seconds: 10)
    let added = 1
    let effectiveFPS = fps * Double(1 + added)
    let minFrames = Int(effectiveFPS * (minimumHeartBeatDurationMs / 1000))
    let maxFrames = Int(effectiveFPS * (maximumHeartBeatDurationMs / 1000))

    let framePublisher = frames.publisher.setFailureType(to: Error.self).eraseToAnyPublisher()
    let signal = framePublisher
      .map { Frame(x: $0.ms, y: $0.colorStat.rgb.red, isInterpolated: false) }
      .interpolating(adding: added, interpolator: makeInterpolator())
      .markPeaksAndTransform(
        minimumPeriod: minFrames, maximumPeriod: maxFrames,
        strategy: getBestStrategy(samplingHz: effectiveFPS)
      )
      .eraseToAnyPublisher()

    guard let (output, _) = signal.collectBlocking(timeout: .now() + 5), let points = output else {
      return XCTFail("pipeline timed out")
    }
    XCTAssertFalse(points.isEmpty)
    XCTAssertTrue(points.contains { $0.isPeak }, "expected at least one detected peak")

    // realTimeQuality must at least be constructible from public types.
    let quality = realTimeQuality(
      signal: signal, signalFPS: effectiveFPS,
      frameInfo: framePublisher, frameInfoFPS: fps
    )
    _ = quality.map { (suggestion: DetectorSuggestion, value: Double) in (suggestion.rawValue, value) }
  }

  func testSummaryFromPublicAPI() throws {
    let points = syntheticFrames(seconds: 20).map {
      Frame(x: $0.ms, y: $0.colorStat.rgb.red, isInterpolated: false)
    }
    let interpolator = makeInterpolator()
    points.forEach(interpolator.send)

    let dropped = [DroppedFrameInfo(ms: 5000), DroppedFrameInfo(ms: 5033)].publisher
      .setFailureType(to: Never.self)
    guard let (ranges, _) = asRanges(dropped, fps: fps).collectBlocking(timeout: .now() + 2),
          let droppedRanges = ranges else {
      return XCTFail("asRanges timed out")
    }

    let summary = summarize(
      points, dropped: droppedRanges, marks: [TimeMark(label: "mid", ms: 10_000)],
      FPS: fps, interpolator: interpolator, adding: 7, includeRawData: false
    )
    let segments = try XCTUnwrap(summary["segments"] as? [NSDictionary])
    XCTAssertEqual(segments.count, 2, "one segment either side of the time mark")
    let stats = try XCTUnwrap(segments[0]["stats"] as? NSDictionary)
    let bpm = try XCTUnwrap(stats["bpm"] as? Double)
    XCTAssertEqual(bpm, 60, accuracy: 3, "synthetic signal is 1 beat per second")
  }

}
