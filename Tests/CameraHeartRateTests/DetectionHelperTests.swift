// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
import Combine
@testable import CameraHeartRate

final class DetectionHelperTests: XCTestCase {
  private let fps = 30.0
  private let minimumPeriod = 15
  private let maximumPeriod = 69

  private var pulse: [TestPoint] {
    pulseTrain(peaksMs: regularPeaks(intervalMs: 1000, durationMs: 10_000), fps: fps, durationMs: 10_000)
  }

  private func strategy(_ smoothing: PeakDetectionSmoothing) -> PeakDetectionStrategy {
    PeakDetectionStrategy(smoothing: smoothing, detecting: .difference(threshold: 0))
  }

  // MARK: array helpers

  func testArrayHelpersAgreeOnThePeaks() {
    let expected = regularPeaks(intervalMs: 1000, durationMs: 10_000)
    let s = strategy(.none)
    XCTAssertEqual(pulse.filterPeaks(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: s).map(\.timeMs), expected)
    XCTAssertEqual(pulse.filterPeaksAndTransform(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: s).map(\.timeMs), expected)
    XCTAssertEqual(pulse.markPeaksAndTransform(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: s)
      .filter(\.isPeak).map(\.timeMs), expected)
  }

  func testMovingAverageSmoothingStillFindsEachBeat() {
    let found = pulse.filterPeaks(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy(.movingAverage(window: 5)))
      .map(\.timeMs)
    XCTAssertEqual(found.count, 9, "\(found)")
    for (beat, expected) in zip(found, regularPeaks(intervalMs: 1000, durationMs: 10_000)) {
      XCTAssertEqual(beat, expected, accuracy: 1000 / fps)
    }
    let unsmoothed = pulse.filterPeaks(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy(.movingAverage(window: 1)))
    XCTAssertEqual(unsmoothed.map(\.timeMs), regularPeaks(intervalMs: 1000, durationMs: 10_000), "a window of one changes nothing")
  }

  func testWaveletSmoothingNeverInventsOrReordersPoints() {
    let input = pulse
    let out = input.markPeaks(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy(.wavelet)).map(\.timeMs)
    XCTAssertFalse(out.isEmpty)
    XCTAssertEqual(out, out.sorted())
    XCTAssertTrue(Set(out).isSubset(of: Set(input.map(\.timeMs))))
  }

  func testTheDefaultStrategyFindsAPulse() {
    let found = pulse.filterPeaks(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: getBestStrategy(samplingHz: fps))
    XCTAssertEqual(found.count, 9)
  }

  // MARK: interpolation helpers

  func testInterpolatingAnArrayFillsTheGaps() {
    let points = (0..<20).map { TestPoint(timeMs: Double($0) * 100, value: sin(Double($0) / 3), isPeak: false, isInterpolated: false, expectedPeak: nil) }
    let filled = points.interpolate(adding: 3, interpolator: freshInterpolator())
    XCTAssertEqual(filled.count, 19 * 4 + 1)
    XCTAssertEqual(filled.filter { !$0.isInterpolated }.map(\.timeMs), points.map(\.timeMs))
    XCTAssertEqual(filled.map(\.timeMs), filled.map(\.timeMs).sorted())
    XCTAssertTrue([TestPoint]().interpolate(adding: 3, interpolator: freshInterpolator()).isEmpty)
  }

  func testTheSplineGrowsPastItsInitialCapacity() {
    let spline = CubicSplineInterpolator(boundary: .natural)
    for i in 0..<5000 { spline.send(Double(i), Double(i % 7)) }
    XCTAssertEqual(spline.interpolate(4000), Double(4000 % 7), accuracy: 1e-9, "a known point")
    XCTAssertEqual(spline.interpolate(4998), Double(4998 % 7), accuracy: 1e-9)
  }

  func testInterpolatedPointsReportTheirSource() {
    let real = DerivedSample(source: TestPoint(timeMs: 0, value: 0, isPeak: false, isInterpolated: false, expectedPeak: nil))
    let made = DerivedSample(source: TestPoint(timeMs: 0, value: 0, isPeak: false, isInterpolated: true, expectedPeak: nil))
    XCTAssertFalse(real.isInterpolated)
    XCTAssertTrue(made.isInterpolated)
  }

  // MARK: summary

  func testTheSummaryCanIncludeEveryProcessedPoint() throws {
    let points = pulseTrain(peaksMs: regularPeaks(intervalMs: 1000, durationMs: 20_000), fps: fps, durationMs: 20_000)
    let summary = summarize(points, dropped: [], marks: [], FPS: fps, interpolator: freshInterpolator(), adding: 1, includeRawData: true)
    let raw = try XCTUnwrap(summary["rawData"] as? [NSDictionary])
    XCTAssertEqual(raw.count, 2 * points.count - 1)
    XCTAssertEqual(raw.filter { $0["interpolated"] as? Bool == true }.count, points.count - 1)
    XCTAssertEqual(raw.filter { $0["peak"] as? Bool == true }.count, 19)
    XCTAssertNotNil(raw.first?["ms"] as? Double)
    XCTAssertNotNil(raw.first?["signal"] as? Double)

    let lean = summarize(points, dropped: [], marks: [], FPS: fps, interpolator: freshInterpolator(), adding: 1, includeRawData: false)
    XCTAssertEqual((lean["rawData"] as? [NSDictionary])?.count, 0)
  }

  func testASingleBeatGivesNoHeartRate() throws {
    let points = pulseTrain(peaksMs: [1500], fps: fps, durationMs: 3000)
    let summary = summarize(points, dropped: [], marks: [], FPS: fps, interpolator: freshInterpolator(), adding: 1, includeRawData: false)
    let stats = try XCTUnwrap(firstSegmentStats(summary))
    XCTAssertEqual(stats["count"] as? Double, 0)
    XCTAssertEqual(stats["bpm"] as? Double, 0)
    XCTAssertEqual(stats["rmssd"] as? Double, 0)
  }

  // MARK: quality

  func testQualityOfMissingOrUnusableIntervalsIsZero() {
    XCTAssertEqual(determineSegmentQuality(nil).quality, 0)
    let empty = SegmentIntervals(startMs: 0, endMs: 1000, firstPeakMs: nil, lastPeakMs: nil, [])
    XCTAssertNil(getDecentStats(empty))
    XCTAssertEqual(determineSegmentQuality(empty).quality, 0)
    let absurd = SegmentIntervals(startMs: 0, endMs: 10_000, firstPeakMs: 0, lastPeakMs: 9000, [10, 20, 9000])
    XCTAssertNil(getDecentStats(absurd), "no interval is a plausible heart beat")
    XCTAssertEqual(determineSegmentQuality(absurd).count, 0)
  }

  func testDecentStatsAreTakenFromPlausibleIntervals() throws {
    let segment = SegmentIntervals(startMs: 0, endMs: 20_000, firstPeakMs: 0, lastPeakMs: 10_000,
                                   [100, 900, 950, 1000, 1050, 1100, 9000])
    let stats = try XCTUnwrap(getDecentStats(segment))
    XCTAssertEqual(stats.median, 1000)
    XCTAssertEqual(stats.p10, 900)
    XCTAssertEqual(stats.p90, 1100)
  }

  func testUnevenIntervalsLowerTheQuality() {
    let steady = SegmentIntervals(startMs: 0, endMs: 10_000, firstPeakMs: 0, lastPeakMs: 9000, [Double](repeating: 1000, count: 9))
    let erratic = SegmentIntervals(startMs: 0, endMs: 10_000, firstPeakMs: 0, lastPeakMs: 9000,
                                   [1000, 400, 1000, 1000, 1900, 1000, 300, 1000, 1000])
    XCTAssertEqual(determineSegmentQuality(steady).quality, 1)
    XCTAssertLessThan(determineSegmentQuality(erratic).quality, 1)
    XCTAssertGreaterThan(determineSegmentQuality(erratic).badCount, 0)
  }

  func testDarkEdgesWithAStrongRedCentreMeanPressHarder() {
    // a covered lens with dark corners: colours vary across the frame but the frame is almost all red
    let stat = ColorStat(rgb: RGBA(red: 0.6, green: 0.02, blue: 0.02, alpha: 1),
                         minR: 0, maxR: 250, minG: 0, maxG: 60, minB: 0, maxB: 30, minV: 0, maxV: 50)
    XCTAssertEqual(detectorSuggestion(for: stat), .pressHarder)
  }
}
