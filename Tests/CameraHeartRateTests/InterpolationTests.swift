// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
import Combine
@testable import CameraHeartRate

final class InterpolationTests: XCTestCase {

  private func points(_ n: Int) -> [TestPoint] {
    (0..<n).map { TestPoint(timeMs: Double($0) * 100, value: sin(Double($0)), isPeak: false, isInterpolated: false, expectedPeak: nil) }
  }

  private func interpolated(_ input: [TestPoint], adding: Int,
                            interpolator: SampleInterpolator<TestPoint, CubicSplineInterpolator> = freshInterpolator()) -> [TestPoint] {
    collectSync(input.publisher.interpolating(adding: adding, interpolator: interpolator))
  }

  func testAddingNoPointsPassesRealPointsThrough() throws {
    try skipKnownBug("interpolating(adding: 0) builds the range 0..<-1 and traps")
    let input = points(10)
    // the stream ends on a real point and drops the last two (they have no look-ahead)
    XCTAssertEqual(interpolated(input, adding: 0).map(\.timeMs), input.prefix(8).map(\.timeMs))
  }

  func testShortStreamsDoNotCrash() throws {
    try skipKnownBug("interpolating force-unwraps a missing point on streams shorter than four")
    XCTAssertEqual(interpolated(points(0), adding: 1).count, 0)
    XCTAssertEqual(interpolated(points(1), adding: 1).count, 0)
    XCTAssertEqual(interpolated(points(2), adding: 1).count, 0)
    XCTAssertEqual(interpolated(points(3), adding: 1).map(\.timeMs), [0])
  }

  func testSplineIgnoresRepeatedAndBackwardsTimestamps() throws {
    try skipKnownBug("the spline traps on repeated or backwards timestamps")
    let spline = CubicSplineInterpolator(boundary: .natural)
    for i in 0..<20 { spline.send(Double(i) * 100, sin(Double(i))) }
    spline.send(1900, 5)   // repeated timestamp
    spline.send(1500, -5)  // out of order
    for i in 20..<40 { spline.send(Double(i) * 100, sin(Double(i))) }
    for q in stride(from: 0.0, through: 3900, by: 50) {
      let y = spline.interpolate(q)
      XCTAssertFalse(y.isNaN, "NaN at \(q)")
      XCTAssertLessThan(abs(y), 2, "spline blew up at \(q)")
    }
  }

  func testInterpolatingPublisherCanBeSubscribedTwiceWithOneInterpolator() throws {
    try skipKnownBug("the spline traps on points it has already seen")
    let publisher = points(40).publisher.interpolating(adding: 1, interpolator: freshInterpolator())
    let first = collectSync(publisher)
    let second = collectSync(publisher)
    XCTAssertEqual(first.map(\.timeMs), second.map(\.timeMs))
    for (a, b) in zip(first, second) {
      XCTAssertFalse(b.value.isNaN)
      XCTAssertEqual(a.value, b.value, accuracy: 0.05)
    }
  }
}
