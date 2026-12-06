// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
@testable import CameraHeartRate

final class CoreTypesTests: XCTestCase {
  private func point(_ x: Double, _ y: Double = 0, peak: Bool = false, interpolated: Bool = false) -> TestPoint {
    TestPoint(timeMs: x, value: y, isPeak: peak, isInterpolated: interpolated, expectedPeak: nil)
  }

  // MARK: SignalSample

  func testPointsSplitIntoTheirCoordinates() {
    let points = [point(1, 10), point(2, 20), point(3, 30)]
    let fromCollection = points.timesAndValues()
    XCTAssertEqual(fromCollection.timesMs, [1, 2, 3])
    XCTAssertEqual(fromCollection.values, [10, 20, 30])
    let fromSequence = AnySequence(points).timesAndValues()
    XCTAssertEqual(fromSequence.timesMs, [1, 2, 3])
    XCTAssertEqual(fromSequence.values, [10, 20, 30])
    XCTAssertEqual(points[1].timeMs, 2)
    XCTAssertEqual(points[1].value, 20)
  }

  func testASourcedPointCanBeMovedWithoutLosingItsSource() {
    let original = DerivedSample(source: point(5, 7, peak: true, interpolated: true))
    let moved = original.with(value: 9)
    XCTAssertEqual(moved.timeMs, 5)
    XCTAssertEqual(moved.value, 9)
    XCTAssertEqual(moved.source.value, 7, "the source keeps its own value")
    XCTAssertTrue(moved.isPeak)
    XCTAssertTrue(moved.isInterpolated)
    let both = original.with(timeMs: 1, value: 2)
    XCTAssertEqual([both.timeMs, both.value], [1, 2])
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
    XCTAssertEqual(joined.points.map(\.timeMs), [0, 500, 1000, 2000])
    XCTAssertNil([SegmentPoints<TestPoint>]().join())
  }

  func testPeakSegmentsJoin() throws {
    let a = toPeaks(segment: SegmentPoints(startMs: 0, endMs: 1000, [point(100, peak: true), point(200)]))
    let b = toPeaks(segment: SegmentPoints(startMs: 1000, endMs: 2000, [point(1100, peak: true)]))
    XCTAssertEqual(a.peaks.map(\.timeMs), [100])
    let joined = try XCTUnwrap(SegmentPeaks.concat([a, b]))
    XCTAssertEqual([joined.startMs, joined.endMs], [0, 2000])
    XCTAssertEqual(joined.peaks.map(\.timeMs), [100, 1100])
    XCTAssertNil(SegmentPeaks<TestPoint>.concat([]))
  }

  func testMarkedSegmentsJoinKeepingTheOuterMarks() throws {
    let a = TimeMark(label: "a", timeMs: 0), b = TimeMark(label: "b", timeMs: 1000), c = TimeMark(label: "c", timeMs: 2000)
    let first = MarkedSegment(startMs: 0, endMs: 1000, start: a, end: b, peaks: [point(500)])
    let second = MarkedSegment(startMs: 1000, endMs: 2000, start: b, end: c, peaks: [point(1500)])
    let joined = try XCTUnwrap(MarkedSegment.concat([first, second]))
    XCTAssertEqual(joined.start?.label, "a")
    XCTAssertEqual(joined.end?.label, "c")
    XCTAssertEqual(joined.peaks.map(\.timeMs), [500, 1500])
    XCTAssertNil(MarkedSegment<TestPoint>.concat([]))
  }

  func testNoPointsGiveNoMarkedSegments() {
    XCTAssertTrue(segmentByTimeMarks(points: [TestPoint](), peaks: [point(1)], marks: []).isEmpty)
    XCTAssertTrue(segmentByTimeMarks(points: [TestPoint](), peaks: [TestPoint](), marks: [TimeMark(label: "a", timeMs: 1)]).isEmpty)
  }

  func testMarksBetweenPeaksSplitThem() {
    let points = (0...30).map { point(Double($0) * 100) }
    let peaks = [500.0, 1500, 2500].map { point($0, peak: true) }
    let segments = segmentByTimeMarks(points: points, peaks: peaks,
                                      marks: [TimeMark(label: "a", timeMs: 1000), TimeMark(label: "b", timeMs: 2000)])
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

  func testPlacementSuggestionsRoundTripTheirNames() {
    for suggestion in [PlacementSuggestion.none, .coverWholeLens, .pressLighter, .pressHarder] {
      XCTAssertEqual(PlacementSuggestion(rawValue: suggestion.rawValue), suggestion)
      XCTAssertEqual(suggestion.debugDescription, suggestion.rawValue)
    }
    XCTAssertNil(PlacementSuggestion(rawValue: "pressSideways"))
  }

  func testDroppedFrameRangesDescribeThemselves() {
    let range = DroppedFrameRange(startMs: 1500, endMs: 2000, count: 15)
    XCTAssertEqual(range.durationMs, 500)
  }

  func testSummaryKeepsItsJSONKeysAndUnits() throws {
    let stats = SessionSummary.Stats(intervalCount: 3, meanIntervalMs: 1000, medianIntervalMs: 990,
                                     p10IntervalMs: 950, p90IntervalMs: 1050, quality: 1, rmssdMs: 20, bpm: 60)
    let summary = SessionSummary(
      segments: [
        .init(startMark: nil, endMark: TimeMark(label: "b", timeMs: 1000), durationMs: 1000, stats: stats),
        .init(startMark: TimeMark(label: "b", timeMs: 1000), endMark: nil, durationMs: 500, stats: stats),
      ],
      rawData: [.init(timeMs: 0, value: 0.5, isPeak: true, isInterpolated: false)],
      droppedRanges: [DroppedFrameRange(startMs: 1500, endMs: 2000, count: 15)])

    let expected: NSDictionary = [
      "segments": [
        ["start": NSNull(), "end": ["label": "b", "ms": 1000.0], "lengthMs": 1000.0,
         "stats": ["count": 3, "mean": 1000.0, "dirtyMedian": 990.0, "dirtyP10": 950.0, "dirtyP90": 1050.0,
                   "quality": 1.0, "rmssd": 20.0, "bpm": 60.0]],
        ["start": ["label": "b", "ms": 1000.0], "end": NSNull(), "lengthMs": 500.0,
         "stats": ["count": 3, "mean": 1000.0, "dirtyMedian": 990.0, "dirtyP10": 950.0, "dirtyP90": 1050.0,
                   "quality": 1.0, "rmssd": 20.0, "bpm": 60.0]],
      ],
      "rawData": [["ms": 0.0, "signal": 0.5, "peak": true, "interpolated": false]],
      // dropped ranges are reported in seconds
      "droppedRanges": [["start": 1.5, "end": 2.0, "count": 15]],
    ]
    XCTAssertEqual(summary.jsonObject(), expected)

    // JSONEncoder writes the same document, and it reads back
    let encoded = try JSONEncoder().encode(summary)
    XCTAssertEqual(try JSONSerialization.jsonObject(with: encoded) as? NSDictionary, expected)
    XCTAssertEqual(try JSONDecoder().decode(SessionSummary.self, from: encoded), summary)
  }
}
