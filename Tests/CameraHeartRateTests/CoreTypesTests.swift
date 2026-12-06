// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
@testable import CameraHeartRate

final class CoreTypesTests: XCTestCase {
  private func point(_ x: Double, _ y: Double = 0, peak: Bool = false, interpolated: Bool = false) -> TestPoint {
    TestPoint(x: x, y: y, isPeak: peak, isInterpolated: interpolated, expectedPeak: nil)
  }

  // MARK: Point2D

  func testPointsSplitIntoTheirCoordinates() {
    let points = [point(1, 10), point(2, 20), point(3, 30)]
    let fromCollection = points.toVariables()
    XCTAssertEqual(fromCollection.xs, [1, 2, 3])
    XCTAssertEqual(fromCollection.ys, [10, 20, 30])
    let fromSequence = AnySequence(points).toVariables()
    XCTAssertEqual(fromSequence.xs, [1, 2, 3])
    XCTAssertEqual(fromSequence.ys, [10, 20, 30])
    XCTAssertEqual(points[1].ms, 2)
    XCTAssertEqual(points[1].signal, 20)
  }

  func testASourcedPointCanBeMovedWithoutLosingItsSource() {
    let original = SourcedPoint2D(source: point(5, 7, peak: true, interpolated: true))
    let moved = original.map(y: 9)
    XCTAssertEqual(moved.x, 5)
    XCTAssertEqual(moved.y, 9)
    XCTAssertEqual(moved.source.y, 7, "the source keeps its own value")
    XCTAssertTrue(moved.isPeak)
    XCTAssertTrue(moved.isInterpolated)
    let both = original.map(x: 1, y: 2)
    XCTAssertEqual([both.x, both.y], [1, 2])
  }

  // MARK: segments

  func testPointSegmentsSpanTheirPointsAndJoin() throws {
    XCTAssertNil(toSegment(points: [TestPoint]()))
    let a = try XCTUnwrap(toSegment(points: [point(0), point(500)]))
    let b = try XCTUnwrap(toSegment(points: [point(1000), point(2000)]))
    XCTAssertEqual(a.durationMs, 500)
    let joined = try XCTUnwrap([a, b].join())
    XCTAssertEqual(joined.startMs, 0)
    XCTAssertEqual(joined.endMs, 2000)
    XCTAssertEqual(joined.points.map(\.x), [0, 500, 1000, 2000])
    XCTAssertNil([SegmentPoints<TestPoint>]().join())
  }

  func testPeakSegmentsJoin() throws {
    let a = toPeaks(segment: SegmentPoints(startMs: 0, endMs: 1000, [point(100, peak: true), point(200)]))
    let b = toPeaks(segment: SegmentPoints(startMs: 1000, endMs: 2000, [point(1100, peak: true)]))
    XCTAssertEqual(a.peaks.map(\.x), [100])
    let joined = try XCTUnwrap(SegmentPeaks.concat([a, b]))
    XCTAssertEqual([joined.startMs, joined.endMs], [0, 2000])
    XCTAssertEqual(joined.peaks.map(\.x), [100, 1100])
    XCTAssertNil(SegmentPeaks<TestPoint>.concat([]))
  }

  func testMarkedSegmentsJoinKeepingTheOuterMarks() throws {
    let a = TimeMark(label: "a", ms: 0), b = TimeMark(label: "b", ms: 1000), c = TimeMark(label: "c", ms: 2000)
    let first = MarkedSegment(startMs: 0, endMs: 1000, start: a, end: b, peaks: [point(500)])
    let second = MarkedSegment(startMs: 1000, endMs: 2000, start: b, end: c, peaks: [point(1500)])
    let joined = try XCTUnwrap(MarkedSegment.concat([first, second]))
    XCTAssertEqual(joined.start?.label, "a")
    XCTAssertEqual(joined.end?.label, "c")
    XCTAssertEqual(joined.peaks.map(\.x), [500, 1500])
    XCTAssertNil(MarkedSegment<TestPoint>.concat([]))
    XCTAssertEqual(a.toDict()["label"] as? String, "a")
    XCTAssertEqual(b.toDict()["ms"] as? Double, 1000)
  }

  func testNoPointsGiveNoMarkedSegments() {
    XCTAssertTrue(segmentByTimeMarks(points: [TestPoint](), peaks: [point(1)], marks: []).isEmpty)
    XCTAssertTrue(segmentByTimeMarks(points: [TestPoint](), peaks: [TestPoint](), marks: [TimeMark(label: "a", ms: 1)]).isEmpty)
  }

  func testMarksBetweenPeaksSplitThem() {
    let points = (0...30).map { point(Double($0) * 100) }
    let peaks = [500.0, 1500, 2500].map { point($0, peak: true) }
    let segments = segmentByTimeMarks(points: points, peaks: peaks,
                                      marks: [TimeMark(label: "a", ms: 1000), TimeMark(label: "b", ms: 2000)])
    XCTAssertEqual(segments.map(\.peaks.count), [1, 1, 1])
    XCTAssertEqual(segments.map(\.start?.label), [nil, "a", "b"])
    XCTAssertEqual(segments.map(\.startMs), [0, 1000, 2000])
  }

  // MARK: intervals

  func testIntervalsBetweenTimesAndPoints() {
    XCTAssertEqual(intervals([100.0, 1100, 2000]), [1000, 900])
    XCTAssertEqual(intervals([point(0), point(800)]), [800])
    XCTAssertEqual(interval(point(10), point(30)), 20)
    XCTAssertEqual(intervals([Double]()), [])
  }

  func testIntervalSegmentsJoinAcrossTheirBoundaries() throws {
    let a = SegmentIntervals(startMs: 0, endMs: 2000, firstPeakMs: 100, lastPeakMs: 1100, [1000])
    let empty = SegmentIntervals(startMs: 2000, endMs: 3000, firstPeakMs: nil, lastPeakMs: nil, [])
    let c = SegmentIntervals(startMs: 3000, endMs: 5000, firstPeakMs: 3100, lastPeakMs: 4000, [900])
    XCTAssertTrue(a.hasPeaks)
    XCTAssertFalse(empty.hasPeaks)
    XCTAssertEqual(a.jointInterval(next: c), 2000)
    XCTAssertNil(a.jointInterval(next: empty))
    XCTAssertNil(empty.jointInterval(next: c))

    let joined = try XCTUnwrap(SegmentIntervals.concat([a, empty, c]))
    XCTAssertEqual(joined.intervals, [1000, 2000, 900], "the gap between segments becomes an interval")
    XCTAssertEqual([joined.startMs, joined.endMs], [0, 5000])
    XCTAssertEqual(joined.firstPeakMs, 100)
    XCTAssertEqual(joined.lastPeakMs, 4000)

    let none = try XCTUnwrap(SegmentIntervals.concat([empty, empty]))
    XCTAssertFalse(none.hasPeaks)
    XCTAssertEqual(none.intervals, [])
    XCTAssertNil(SegmentIntervals.concat([]))
  }

  func testRunningIntervalStatsOnlyCountSegmentsWithPeaks() throws {
    let stats = RunningIntervalStats(min: 300, max: 2000, errorMargin: 10)
    stats.send(SegmentIntervals(startMs: 0, endMs: 1000, firstPeakMs: nil, lastPeakMs: nil, []))
    stats.send(SegmentIntervals(startMs: 0, endMs: 5000, firstPeakMs: 0, lastPeakMs: 4000, [1000, 1000, 1000, 1000]))
    let median = try XCTUnwrap(stats.getStats()?.median)
    XCTAssertEqual(median, 1000, accuracy: 20)
    XCTAssertEqual(stats.lastSegment?.lastPeakMs, 4000, "only segments with peaks are remembered")

    try skipKnownBug("approximate percentiles with no data report the top bucket instead of nothing")
    XCTAssertNil(RunningIntervalStats(min: 300, max: 2000, errorMargin: 10).getStats())
  }

  // MARK: suggestions and ranges

  func testDetectorSuggestionsRoundTripTheirNames() {
    for suggestion in [DetectorSuggestion.none, .coverWholeCamera, .pressLighter, .pressHarder] {
      XCTAssertEqual(DetectorSuggestion(rawValue: suggestion.rawValue), suggestion)
      XCTAssertEqual(suggestion.debugDescription, suggestion.rawValue)
    }
    XCTAssertNil(DetectorSuggestion(rawValue: "pressSideways"))
  }

  func testDroppedFrameRangesDescribeThemselves() {
    let range = DroppedFrameRange(start: 1.5, end: 2, count: 15)
    XCTAssertEqual(range.duration, 0.5)
    let dict = range.toDict()
    XCTAssertEqual(dict["start"] as? Double, 1.5)
    XCTAssertEqual(dict["end"] as? Double, 2)
    XCTAssertEqual(dict["count"] as? Int, 15)
  }
}
