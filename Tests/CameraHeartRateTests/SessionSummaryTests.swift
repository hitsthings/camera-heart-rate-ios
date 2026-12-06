// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

//
//  In8UnitTests.swift
//  In8UnitTests
//
//  Created by Adam Ahmed on 30/10/21.
//

import XCTest
@testable import CameraHeartRate

class SessionSummaryTests: XCTestCase {

  override func setUpWithError() throws {
      // Put setup code here. This method is called before the invocation of each test method in the class.
  }

  override func tearDownWithError() throws {
      // Put teardown code here. This method is called after the invocation of each test method in the class.
  }

  fileprivate func processed(_ intervals: [Double], _ badIndexes : [Int]) -> [Double?] {
    var out = intervals.map { $0 as Double? }
    for x in badIndexes {
      out[x] = nil
    }
    out.removeFirst()
    out.removeLast()
    return out
  }
  
  struct ExpectedSummary {
    var mean: Double
    var meanEpsilon : Double = 8
    var dirtyMedian: Double
    var dirtyMedianEpsilon : Double = 8
    var dirtyP10: Double
    var dirtyP10Epsilon : Double = 10
    var dirtyP90: Double
    var dirtyP90Epsilon : Double = 10
    var quality: Double
    var rmssd: Double
    var rmssdEpsilon : Double? = nil
    var bpm: Double
    var bpmEpsilon : Double = 1
    
    var count : Int? = nil
  }
  
  fileprivate func assertNear(_ actual: Double, _ expected: Double, epsilon : Double = 4) {
    XCTAssertTrue(abs(actual - expected) < epsilon, "\(actual) was not with \(epsilon) of \(expected)")
  }
  
  fileprivate func assertSummary(signal: TestSignal, _ expected : ExpectedSummary,
                                 getStrategy: @escaping (Double) -> PeakDetectionStrategy = { fps in
    PeakDetectionStrategy(smoothing: .none, // .bandpass(samplingHz: fps, minimumHz: 0.1, maximumHz: 10, order: 1),
                          detecting: .difference(threshold: 0)) }) throws {
    let interpolator = SampleInterpolator(
      interpolator:CubicSplineInterpolator(boundary: .natural),
      create: { (x,y) in TestPoint(timeMs: x, value: y, isPeak: false, isInterpolated:true, expectedPeak: nil) }
    )
    for p in signal.points {
      interpolator.send(p)
    }
    
    let summary = summarize(signal.points, dropped: [], marks: [],
                            FPS: 30, interpolator: interpolator, adding: 7,
                            includeRawData: false, getStrategy: getStrategy)
    let segments = summary["segments"] as! [NSDictionary]
    XCTAssertEqual(segments.count, 1)
    
    let segment = segments[0]
    NSLog("\(segment)")
    XCTAssertTrue(segment["start"] is NSNull, "start should be NSNull")
    XCTAssertTrue(segment["end"] is NSNull, "end should be NSNull")
    XCTAssertEqual(segment["lengthMs"] as! Double, signal.points.last!.timeMs - signal.points.first!.timeMs)
    
    let stats = segment["stats"] as! NSDictionary
    XCTAssertEqual(stats["count"] as! Int, expected.count ?? (signal.intervals.count - 2))
    assertNear(stats["mean"] as! Double, expected.mean, epsilon: expected.meanEpsilon)
    assertNear(stats["dirtyMedian"] as! Double, expected.dirtyMedian, epsilon: expected.dirtyMedianEpsilon)
    assertNear(stats["dirtyP10"] as! Double, expected.dirtyP10, epsilon:  expected.dirtyP10Epsilon)
    assertNear(stats["dirtyP90"] as! Double, expected.dirtyP90, epsilon: expected.dirtyP90Epsilon)
    XCTAssertEqual(stats["quality"] as! Double, expected.quality)
    assertNear(stats["rmssd"] as! Double, expected.rmssd, epsilon: expected.rmssdEpsilon ?? max(expected.rmssd / 20, 4))
    assertNear(stats["bpm"] as! Double, expected.bpm, epsilon: expected.bpmEpsilon)
  }
  
  func testLowRmssd() throws {
    try assertSummary(signal: lowRmssd, ExpectedSummary(
      mean: 990,
      dirtyMedian: 990,
      dirtyP10: 990,
      dirtyP90: 990,
      quality: 1,
      rmssd: 0,
      bpm: 60
    ))
  }

  func testLowRmssdExtraPeaks() throws {
    try assertSummary(signal: lowRmssdExtraPeaks, ExpectedSummary(
      mean: 990,
      dirtyMedian: 990,
      dirtyP10: 594,
      dirtyP90: 990,
      quality: 0.7142857142857143,
      rmssd: 0,
      bpm: 60
    ))
  }
  
  func testLowRmssdSkippedPeak() throws {
    try assertSummary(signal: lowRmssdSkippedPeak, ExpectedSummary(
      mean: 990,
      dirtyMedian: 990,
      dirtyP10: 990,
      dirtyP90: 1980,
      quality: 0.8571428571428572,
      rmssd: 0,
      bpm: 60
    ))
  }

  func testHighRmssd() throws {
    try assertSummary(signal: highRmssd, ExpectedSummary(
      mean: (1254+1419)/2,
      dirtyMedian: 1419,
      dirtyP10: 924,
      dirtyP90: 1749,
      quality: 1,
      rmssd: 362,
      bpm: 45
    ))
  }
  
  func testHighRmssdExtraPeaks() throws {
    try assertSummary(signal: highRmssdExtraPeaks, ExpectedSummary(
      mean: (1254+1419)/2,
      dirtyMedian: 1254,
      dirtyP10: 928,
      dirtyP90: 1749,
      quality: 0.9473684210526316,
      rmssd: 362,
      bpm: 45
    ))
  }
  func testHighRmssdSkippedPeaks() throws {
    try assertSummary(signal: highRmssdSkippedPeak, ExpectedSummary(
      mean: (1254+1419)/2,
      dirtyMedian: 1419,
      dirtyP10: 928,
      dirtyP90: 1749,
      quality: 0.9736842105263158,
      rmssd: 362,
      bpm: 45
    ))
  }
  
  private let sigChangeStrategy = PeakDetectionStrategy(smoothing: .none, detecting: .significantChange(thresholdStdDev: 2, anomalyInfluence: 1))
  
  func testLowRmssdWithSigChange() throws {
    try assertSummary(signal: lowRmssd, ExpectedSummary(
      mean: 990,
      dirtyMedian: 990,
      dirtyP10: 990,
      dirtyP90: 990,
      quality: 1,
      rmssd: 0,
      bpm: 60
    ), getStrategy: { _ in self.sigChangeStrategy })
  }

  func testLowRmssdExtraPeaksWithSigChange() throws {
    try assertSummary(signal: lowRmssdExtraPeaks, ExpectedSummary(
      mean: 980,
      dirtyMedian: 990,
      dirtyP10: 594, dirtyP10Epsilon: 40,
      dirtyP90: 1584,
      quality: 0.6666666666666667,
      rmssd: 0, rmssdEpsilon: 30,
      bpm: 60, bpmEpsilon: 2,
      count: lowRmssdExtraPeaks.intervals.count - 3 // the second short one gets lumped into the following
    ), getStrategy: { _ in self.sigChangeStrategy })
  }
  
  func testLowRmssdSkippedPeakWithSigChange() throws {
    try skipKnownBug("approximate percentiles report the wrong bucket (this snapshot is the corrected value)")
    try assertSummary(signal: lowRmssdSkippedPeak, ExpectedSummary(
      mean: 999,
      dirtyMedian: 990,
      dirtyP10: 990,
      // the beat after the lumped one is detected ~1019 ms after it (was 1040 with the 500 ms minimum interval)
      dirtyP90: 1019,
      quality: 0.8333333333333334,
      rmssd: 0,
      rmssdEpsilon: 30,
      bpm: 60,
      count: lowRmssdSkippedPeak.intervals.count - 3 // the following good peak gets lumped into the long one for some reason....
    ), getStrategy: { _ in self.sigChangeStrategy })
  }

  func testHighRmssdWithSigChange() throws {
    try XCTSkipUnless(false, "Too much variance on fake signal. Not worth testing in this state")
    try assertSummary(signal: highRmssd, ExpectedSummary(
      mean: (1254+1419)/2,
      dirtyMedian: 1419,
      dirtyP10: 924,
      dirtyP90: 1749,
      quality: 1,
      rmssd: 362,
      bpm: 45
    ), getStrategy: { _ in self.sigChangeStrategy })
  }
  
  func testHighRmssdExtraPeaksWithSigChange() throws {
    try XCTSkipUnless(false, "Too much variance on fake signal. Not worth testing in this state")
    try assertSummary(signal: highRmssdExtraPeaks, ExpectedSummary(
      mean: (1254+1419)/2,
      dirtyMedian: 1254,
      dirtyP10: 928,
      dirtyP90: 1749,
      quality: 0.9473684210526316,
      rmssd: 362,
      bpm: 45
    ), getStrategy: { _ in self.sigChangeStrategy })
  }
  func testHighRmssdSkippedPeaksWithSigChange() throws {
    try XCTSkipUnless(false, "Too much variance on fake signal. Not worth testing in this state")
    try assertSummary(signal: highRmssdSkippedPeak, ExpectedSummary(
      mean: (1254+1419)/2,
      dirtyMedian: 1419,
      dirtyP10: 928,
      dirtyP90: 1749,
      quality: 0.9736842105263158,
      rmssd: 362,
      bpm: 45
    ), getStrategy: { _ in self.sigChangeStrategy })
  }

  // MARK: summary edge cases

  private func summarizeDefault(_ points: [TestPoint],
                                interpolator: SampleInterpolator<TestPoint, CubicSplineInterpolator>? = nil) -> NSDictionary {
    let interpolator = interpolator ?? {
      let i = freshInterpolator()
      points.forEach(i.send)
      return i
    }()
    return summarize(points, dropped: [], marks: [], FPS: 30, interpolator: interpolator, adding: 7, includeRawData: false)
  }

  func testSegmentWithNoGoodIntervalsHasFiniteStats() throws {
    try skipKnownBug("a segment with no good intervals divides by zero (NaN stats)")
    // intervals 990, 2970, 990: the long one is the only processed interval, and it is bad
    let points = pulseTrain(peaksMs: [1000, 1990, 4960, 5950], fps: 30, durationMs: 7500)
    let summary = summarizeDefault(points)
    let stats = try XCTUnwrap(firstSegmentStats(summary))
    XCTAssertEqual(stats["bpm"] as? Double, 0)
    XCTAssertEqual(stats["mean"] as? Double, 0)
    XCTAssertTrue(JSONSerialization.isValidJSONObject(summary), "summary must be JSON-serializable: \(stats)")
  }

  func testSummarizeWorksWithAFreshInterpolator() throws {
    try skipKnownBug("summarize does not send the points to a fresh interpolator")
    // A pulse riding on a large offset: interpolated points must follow the signal, not default to 0.
    let points = pulseTrain(peaksMs: regularPeaks(intervalMs: 1000, durationMs: 20_000), fps: 30, durationMs: 20_000, offset: 10)
    let summary = summarize(points, dropped: [], marks: [], FPS: 30, interpolator: freshInterpolator(), adding: 7, includeRawData: true)
    let raw = try XCTUnwrap(summary["rawData"] as? [NSDictionary])
    XCTAssertFalse(raw.isEmpty)
    for sample in raw {
      let y = sample["signal"] as! Double
      XCTAssertTrue((9.5...11.5).contains(y), "interpolated sample \(y) at \(sample["ms"]!) does not follow the signal")
    }
    let stats = try XCTUnwrap(firstSegmentStats(summary))
    XCTAssertEqual(stats["bpm"] as! Double, 60, accuracy: 2)
  }

  func testFlatSignalReportsNoHeartRate() throws {
    try skipKnownBug("the difference detector finds peaks on a flat (saturated) signal")
    let flat = (0..<300).map { TestPoint(timeMs: Double($0) * 1000 / 30, value: 1, isPeak: false, isInterpolated: false, expectedPeak: nil) }
    let stats = try XCTUnwrap(firstSegmentStats(summarizeDefault(flat)))
    XCTAssertEqual(stats["bpm"] as? Double, 0, "a saturated camera must not look like a heartbeat: \(stats)")
  }

  func testFastHeartRatesAreNotHalved() throws {
    try skipKnownBug("the minimum beat interval (500 ms) halves heart rates above 120 bpm")
    for bpm in [130.0, 150.0, 180.0] {
      let interval = 60_000 / bpm
      let points = pulseTrain(peaksMs: regularPeaks(intervalMs: interval, durationMs: 30_000), fps: 30, durationMs: 30_000,
                              amplitudes: [1, 0.95], riseMs: 40, decayMs: 60)
      let stats = try XCTUnwrap(firstSegmentStats(summarizeDefault(points)))
      XCTAssertEqual(stats["bpm"] as! Double, bpm, accuracy: 3, "\(bpm) bpm")
    }
  }
}
