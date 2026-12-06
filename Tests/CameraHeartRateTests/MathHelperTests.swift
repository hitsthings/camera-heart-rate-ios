// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
import Combine
@testable import CameraHeartRate

final class MathHelperTests: XCTestCase {

  func testMeansOfArraysAndSequences() {
    XCTAssertEqual(mean([1.0, 2, 3, 6]), 3)
    XCTAssertEqual(mean([1.0, 2, 3, 6].lazy.map { $0 * 2 }), 6)
  }

  func testSpreadOfConstantAndEmptyDataIsZero() {
    XCTAssertEqual(stdDev([4.0, 4, 4], mean: 4), 0)
    XCTAssertEqual(stdDev([Double](), mean: 0), 0)
    XCTAssertEqual(stdDev([4.0, 4, 4].lazy.map { $0 }, mean: 4), 0)
    XCTAssertEqual(stdDev([Double]().lazy.map { $0 }, mean: 0), 0)
  }

  func testLinearRegressionOfAUnitSlope() {
    // with equal spread in x and y the slope does not depend on how spread is measured
    let xs: [Double] = [0, 1, 2, 3, 4]
    let fit = linearRegression(xs: xs, ys: xs.map { $0 + 3 })
    XCTAssertEqual(fit.m, 1, accuracy: 1e-9)
    XCTAssertEqual(fit.b, 3, accuracy: 1e-9)
    XCTAssertEqual(fit.get(10), 13, accuracy: 1e-9)
    XCTAssertEqual(fit.error(x: 10, y: 14), 1, accuracy: 1e-9)
  }

  func testSlidingMeanForgetsOldValues() {
    let window = SlidingMean(size: 3)
    XCTAssertNil(window.last)
    XCTAssertFalse(window.isFilled)
    [1.0, 2, 3].forEach(window.receive)
    XCTAssertTrue(window.isFilled)
    XCTAssertEqual(window.mean(), 2)
    window.receive(10)
    XCTAssertEqual(window.last, 10)
    XCTAssertEqual(window.mean(), 5, "1 has left the window")
  }

  func testSlidingStatsTrackMeanAndSpreadOfTheWindow() {
    let stats = SlidingStats(size: 4)
    XCTAssertEqual(stats.stdDev(), 0)
    [2.0, 4, 4, 4, 5, 5, 7, 9].forEach(stats.receive)
    // window is now 5, 5, 7, 9
    XCTAssertTrue(stats.isFilled)
    XCTAssertEqual(stats.last, 9)
    XCTAssertEqual(stats.mean(), 6.5, accuracy: 1e-9)
    XCTAssertEqual(stats.stdDev(), sqrt(2.75), accuracy: 1e-9)
  }

  func testSlidingLinearRegressorFitsTheRecentWindow() {
    let regressor = SlidingLinearRegressor(size: 5)
    // an old line, then a new one that fills the window
    for x in 0..<5 { regressor.receive(x: Double(x), y: 100 - Double(x)) }
    for x in 5..<10 { regressor.receive(x: Double(x), y: 2 * Double(x) + 1) }
    let fit = regressor.regress()
    XCTAssertEqual(fit.m, 2, accuracy: 1e-6)
    XCTAssertEqual(fit.b, 1, accuracy: 1e-6)
  }

  // MARK: filters

  func testLeadingDCRemovalSubtractsTheFirstValue() {
    let filter = LeadingDCRemoval()
    XCTAssertEqual(filter.receive([5.0, 7, 4]), [0, 2, -1])
    XCTAssertEqual(filter.first, 5)
  }

  func testFiltersApplyToTheValuesOfAPointStream() {
    let points = [10.0, 12, 9].enumerated().map {
      DerivedSample(source: TestPoint(timeMs: Double($0.offset), value: $0.element, isPeak: false, isInterpolated: false, expectedPeak: nil))
    }
    let filtered = collectSync(points.publisher.filtered(by: LeadingDCRemoval()))
    XCTAssertEqual(filtered.map(\.value), [0, 2, -1])
    XCTAssertEqual(filtered.map(\.timeMs), [0, 1, 2])
    XCTAssertEqual(filtered.map(\.source.value), [10, 12, 9])
  }

  // MARK: percentiles

  func testPercentilesIgnoreValuesOutsideTheirRange() {
    let percentiles = RunningApproximatePercentiles(min: 300, max: 2000, errorMargin: 10)
    percentiles.send([100, 5000, -3])
    XCTAssertEqual(percentiles.minValue, 300)
    XCTAssertEqual(percentiles.maxI, 170)
    percentiles.send(1000)
    XCTAssertNotNil(percentiles.getStats())
  }
}
