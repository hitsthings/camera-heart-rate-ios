// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
@testable import CameraHeartRate

final class MarkingTests: XCTestCase {
  private let points = (0...300).map { TestPoint(timeMs: Double($0) * 100, value: 0, isPeak: false, isInterpolated: false, expectedPeak: nil) }
  private let a = TimeMark(label: "a", timeMs: 10_000)
  private let b = TimeMark(label: "b", timeMs: 20_000)

  private func peaks(_ ms: [Double]) -> [TestPoint] {
    ms.map { TestPoint(timeMs: $0, value: 1, isPeak: true, isInterpolated: false, expectedPeak: nil) }
  }

  private func describe(_ segments: [MarkedSegment<TestPoint>]) -> [String] {
    segments.map { "\($0.start?.label ?? "-")→\($0.end?.label ?? "-") \(Int($0.startMs))–\(Int($0.endMs)) peaks:\($0.peaks.count)" }
  }

  func testEveryMarkBoundsASegmentEvenAfterTheLastPeak() throws {
    try skipKnownBug("segmentByTimeMarks drops marks after the last peak")
    let segments = segmentByTimeMarks(points: points, peaks: peaks(stride(from: 1000.0, through: 15_000, by: 1000).map { $0 }),
                                      marks: [b, a])
    XCTAssertEqual(describe(segments), [
      "-→a 0–10000 peaks:10",
      "a→b 10000–20000 peaks:5",
      "b→- 20000–30000 peaks:0",
    ])
  }

  func testMarksStillSplitTheRecordingWithoutPeaks() throws {
    try skipKnownBug("segmentByTimeMarks ignores marks when there are no peaks")
    let segments = segmentByTimeMarks(points: points, peaks: [TestPoint](), marks: [a, b])
    XCTAssertEqual(describe(segments), [
      "-→a 0–10000 peaks:0",
      "a→b 10000–20000 peaks:0",
      "b→- 20000–30000 peaks:0",
    ])
  }

  func testNoMarksGivesOneSegment() {
    let segments = segmentByTimeMarks(points: points, peaks: peaks([1000, 2000]), marks: [])
    XCTAssertEqual(describe(segments), ["-→- 0–30000 peaks:2"])
  }
}
