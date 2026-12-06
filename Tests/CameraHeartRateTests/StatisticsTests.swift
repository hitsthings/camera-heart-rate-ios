// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
import Combine
@testable import CameraHeartRate

final class StatisticsTests: XCTestCase {

  // MARK: stdDev / linearRegression

  func testStdDevIsTheSquareRootOfTheVariance() throws {
    try skipKnownBug("stdDev returns the variance")
    XCTAssertEqual(stdDev([0, 4], mean: 2), 2, accuracy: 1e-12)
    XCTAssertEqual(stdDev([0, 2, 4, 6], mean: 3), sqrt(5), accuracy: 1e-12)
    XCTAssertEqual(stdDev(AnySequence([0.0, 4.0]), mean: 2), 2, accuracy: 1e-12, "generic Sequence overload")
  }

  func testLinearRegressionRecoversTheLine() throws {
    try skipKnownBug("stdDev returns the variance, which skews the fitted slope")
    let xs: [Double] = [0, 1, 2, 3, 4]
    let fit = linearRegression(xs: xs, ys: xs.map { 2 * $0 + 1 })
    XCTAssertEqual(fit.m, 2, accuracy: 1e-9)
    XCTAssertEqual(fit.b, 1, accuracy: 1e-9)
  }

  // MARK: SlidingStats

  func testSlidingStatsStdDevNeverGoesNaN() throws {
    try skipKnownBug("SlidingStats lets rounding drift accumulate in the variance")
    // Varying data followed by a constant stretch lets the incremental sum of squares
    // drift a hair below zero; the square root of that must not be NaN.
    var seed: UInt64 = 42
    func next() -> Double {
      seed = seed &* 6364136223846793005 &+ 1442695040888963407
      return Double(seed >> 11) / Double(1 << 53)
    }
    for size in [5, 10, 31, 60] {
      let stats = SlidingStats(size: size)
      for _ in 0..<500 { stats.receive(next() * 1000 - 500) }
      for _ in 0..<(size * 3) {
        stats.receive(0.7)
        XCTAssertFalse(stats.stdDev().isNaN, "stdDev went NaN for window \(size)")
      }
      XCTAssertEqual(stats.stdDev(), 0, accuracy: 1e-6)
    }
  }

  // MARK: RunningApproximatePercentiles

  private func percentiles() -> RunningApproximatePercentiles {
    RunningApproximatePercentiles(min: 500, max: 2307, errorMargin: 33)
  }

  func testPercentilesReportTheBucketThatHoldsTheValue() throws {
    try skipKnownBug("approximate percentiles report the wrong bucket")
    let p = percentiles()
    p.send([Double](repeating: 990, count: 20))
    let stats = try XCTUnwrap(p.getStats())
    // 990 falls in bucket [962, 995), whose midpoint is 978.5
    XCTAssertEqual(stats.median, 978.5)
    XCTAssertEqual(stats.p10, 978.5)
    XCTAssertEqual(stats.p90, 978.5)
  }

  func testPercentilesOfASpreadOfValues() throws {
    try skipKnownBug("approximate percentiles report the wrong bucket")
    let p = percentiles()
    p.send(stride(from: 600.0, through: 1590, by: 10).map { $0 })
    let stats = try XCTUnwrap(p.getStats())
    XCTAssertEqual(stats.p10, 700, accuracy: 33)
    XCTAssertEqual(stats.median, 1095, accuracy: 33)
    XCTAssertEqual(stats.p90, 1500, accuracy: 33)
  }

  func testPercentilesReachTheTopBuckets() throws {
    try skipKnownBug("approximate percentiles report the wrong bucket")
    let p = percentiles()
    p.send([Double](repeating: 2280, count: 10))
    let stats = try XCTUnwrap(p.getStats())
    // 2280 falls in bucket [2249, 2282), midpoint 2265.5
    XCTAssertEqual(stats.median, 2265.5)
  }

  func testPercentilesAreNilWithoutInRangeData() throws {
    try skipKnownBug("approximate percentiles with no data trap converting NaN to Int")
    let p = percentiles()
    XCTAssertNil(p.getStats(), "no data")
    p.send(300)
    p.send(.nan)
    p.send(.infinity)
    XCTAssertNil(p.getStats(), "only out-of-range or non-finite data")
  }

  // MARK: SlidingMax

  private func maxes(_ inputs: [Double], window: Int = 8) -> [Bool] {
    collectSync(SlidingMax(window: window).apply(inputs.publisher, { $0 })).map(\.max)
  }

  func testFlatSignalHasNoMaxima() throws {
    try skipKnownBug("SlidingMax marks every point of a flat run as a maximum")
    XCTAssertEqual(maxes([Double](repeating: 1, count: 30)).filter { $0 }.count, 0)
  }

  func testClippedPeakIsMarkedOnce() {
    let inputs: [Double] = [1, 2, 3, 4, 5, 6, 6, 6, 6, 5, 4, 3, 2, 1, 0, 0]
    XCTAssertEqual(maxes(inputs).filter { $0 }.count, 1)
  }

  func testSlidingMaxRespectsDownstreamDemand() throws {
    try skipKnownBug("the appending publisher ignores downstream demand")
    let inputs = (0..<11).map(Double.init)
    let subscriber = LimitedSubscriber<(max: Bool, element: Double)>(demand: 7)
    SlidingMax<Double>(window: 8).apply(inputs.publisher, { $0 }).subscribe(subscriber)
    XCTAssertEqual(subscriber.received, 7, "must not deliver more values than were requested")
  }

  func testSlidingMaxPublisherCanBeSubscribedTwice() throws {
    try skipKnownBug("SlidingMax.apply keeps its state across subscriptions")
    let inputs: [Double] = [1, 2, 3, 4, 5, 6, 5, 4, 3, 2, 1, 9, 9, 9]
    let publisher = SlidingMax<Double>(window: 8).apply(inputs.publisher, { $0 })
    XCTAssertEqual(collectSync(publisher).map(\.max), collectSync(publisher).map(\.max))
  }
}

/// Requests a fixed amount of demand up front and never more.
final class LimitedSubscriber<Input>: Subscriber {
  typealias Failure = Never
  let demand: Int
  var received = 0
  init(demand: Int) { self.demand = demand }
  func receive(subscription: Subscription) { subscription.request(.max(demand)) }
  func receive(_ input: Input) -> Subscribers.Demand { received += 1; return .none }
  func receive(completion: Subscribers.Completion<Never>) {}
}
