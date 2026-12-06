// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
import Combine
@testable import CameraHeartRate

final class PeakDetectionTests: XCTestCase {
  private let fps = 30.0
  private let minimumPeriod = 15 // 500 ms at 30 fps
  private let maximumPeriod = 69

  private func strategy(_ smoothing: PeakDetectionSmoothing,
                        _ detecting: PeakDetecting = .difference(threshold: 0)) -> PeakDetectionStrategy {
    PeakDetectionStrategy(smoothing: smoothing, detecting: detecting)
  }

  private var smoothings: [(String, PeakDetectionSmoothing)] {
    [("none", .none),
     ("movingAverage", .movingAverage(window: 5)),
     ("bandpass", .bandpass(samplingHz: fps, minimumHz: 0.5, maximumHz: 4, order: 2)),
     ("wavelet", .wavelet)]
  }

  private var detectors: [(String, PeakDetecting)] {
    [("difference", .difference(threshold: 0)),
     ("significantChange", .significantChange(thresholdStdDev: 2, anomalyInfluence: 1))]
  }

  private func peaks(_ points: [TestPoint], _ strategy: PeakDetectionStrategy, minimumPeriod: Int? = nil) -> [Double] {
    points.markPeaks(minimumPeriod: minimumPeriod ?? self.minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
      .filter(\.isPeak).map(\.x)
  }

  // MARK: every point in, every point out

  func testEveryStrategyEmitsEachInputPointExactlyOnce() {
    let input = pulseTrain(peaksMs: regularPeaks(intervalMs: 1000, durationMs: 10_000), fps: fps, durationMs: 10_000)
    for (smoothingName, smoothing) in smoothings {
      for (detectorName, detecting) in detectors {
        let out = input.markPeaks(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod,
                                  strategy: strategy(smoothing, detecting))
        XCTAssertEqual(out.map(\.x), input.map(\.x), "\(smoothingName) + \(detectorName) dropped, duplicated or reordered points")
      }
    }
  }

  // MARK: re-subscription

  func testADetectorGivesTheSameResultEverySubscription() throws {
    // a pulse whose recording ends on a raised plateau leaves a large stale maximum behind
    var input = pulseTrain(peaksMs: regularPeaks(intervalMs: 1000, durationMs: 10_000), fps: fps, durationMs: 10_000)
    input += (0..<10).map { TestPoint(x: 10_000 + Double($0) * 1000 / fps, y: 5, isPeak: false, isInterpolated: false, expectedPeak: nil) }
    for (name, smoothing) in smoothings {
      let detector = input.publisher.markPeaks(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod,
                                               strategy: strategy(smoothing))
      let first = try XCTUnwrap(detector.collectBlocking(timeout: .now() + 5)?.0).filter(\.isPeak).map(\.x)
      let second = try XCTUnwrap(detector.collectBlocking(timeout: .now() + 5)?.0).filter(\.isPeak).map(\.x)
      XCTAssertFalse(first.isEmpty, name)
      XCTAssertEqual(first, second, "\(name): second subscription saw state left over from the first")
    }
  }

  // MARK: flat input

  func testFlatSignalHasNoPeaks() {
    let flat = (0..<300).map { TestPoint(x: Double($0) * 1000 / fps, y: 1, isPeak: false, isInterpolated: false, expectedPeak: nil) }
    for (name, detecting) in detectors {
      XCTAssertEqual(peaks(flat, strategy(.none, detecting)), [], name)
    }
  }

  func testClippedStretchInsideAPulseTrainIsNotFlaggedRepeatedly() {
    var input = pulseTrain(peaksMs: regularPeaks(intervalMs: 1000, durationMs: 12_000), fps: fps, durationMs: 12_000)
    // camera saturates for 2 s
    for i in input.indices where input[i].x >= 4000 && input[i].x < 6000 { input[i].y = 1 }
    for (name, detecting) in detectors {
      let found = peaks(input, strategy(.none, detecting)).filter { $0 >= 4000 && $0 < 6000 }
      XCTAssertLessThanOrEqual(found.count, 1, "\(name) found \(found.count) peaks inside the clipped stretch")
    }
  }

  // MARK: difference threshold

  func testDifferenceThresholdIgnoresBumpsSmallerThanTheThreshold() {
    let small = pulseTrain(peaksMs: regularPeaks(intervalMs: 1000, durationMs: 10_000), fps: fps, durationMs: 10_000,
                           amplitudes: [0.01])
    let big = pulseTrain(peaksMs: regularPeaks(intervalMs: 1000, durationMs: 10_000), fps: fps, durationMs: 10_000)
    XCTAssertEqual(peaks(small, strategy(.none, .difference(threshold: 0.5))), [])
    XCTAssertEqual(peaks(big, strategy(.none, .difference(threshold: 0.5))).count, 9)
    XCTAssertEqual(peaks(small, strategy(.none, .difference(threshold: 0))).count, 9)
  }

  // MARK: significant change orientation

  func testSignificantChangeFindsTheBrightnessMaximumBeforeEachSharpFall() {
    // Raw camera brightness: each beat is a sharp fall followed by a slow recovery, so the
    // brightness maxima sit just before the falls. (This shape, inverted, is what defeats it.)
    let rate = 240.0
    let truth = regularPeaks(intervalMs: 1000, durationMs: 20_000)
    let dips = pulseTrain(peaksMs: truth, fps: rate, durationMs: 20_000, riseMs: 40, decayMs: 200)
    // a little sensor ripple, so the baseline between beats is not exactly flat (zero variance)
    let brightness = dips.map {
      TestPoint(x: $0.x, y: 1 - $0.y + 0.002 * sin(2 * .pi * 13 * $0.x / 1000), isPeak: false, isInterpolated: false, expectedPeak: nil)
    }
    let found = brightness.markPeaks(minimumPeriod: 120, maximumPeriod: 554,
                                     strategy: strategy(.none, .significantChange(thresholdStdDev: 2, anomalyInfluence: 1)))
      .filter(\.isPeak).map(\.x)
    XCTAssertGreaterThanOrEqual(found.count, truth.count - 2, "found \(found)")
    let intervals = zip(found.dropFirst(), found).map { $0 - $1 }
    for interval in intervals {
      XCTAssertEqual(interval, 1000, accuracy: 20, "beats found \(found)")
    }
  }

  // MARK: wavelet

  private func wavelet(_ ys: [Double]) -> [Double] {
    let points = ys.enumerated().map { TestPoint(x: Double($0.offset) * 1000 / fps, y: $0.element, isPeak: false, isInterpolated: false, expectedPeak: nil) }
    let wrapped = points.publisher.map { SourcedPoint2D(source: $0) }
    return collectSync(waveletRebuild(wrapped)).map(\.y)
  }

  func testWaveletKeepsEveryPointAndRemovesAConstantOffset() {
    let out = wavelet([Double](repeating: 5, count: 2000))
    XCTAssertEqual(out.count, 2000)
    XCTAssertLessThan(out.map(abs).max()!, 1e-9, "a constant has no detail at any level")
  }

  func testWaveletPassesItsBandAndStaysBounded() {
    // level-3 detail at 30 fps sits around fs * 3/32 ≈ 2.8 Hz
    let hz = fps * 3 / 32
    let out = wavelet((0..<2000).map { sin(2 * .pi * hz * Double($0) / fps) })
    let settled = out.dropFirst(100).dropLast(100)
    XCTAssertGreaterThan(settled.map(abs).max()!, 0.3, "in-band sine should come through")
    XCTAssertLessThan(settled.map(abs).max()!, 2, "output should stay bounded")
  }
}
