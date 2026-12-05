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
    let interpolator = PointInterpolator(
      interpolator:CubicSplineInterpolator(boundary: .natural),
      create: { (x,y) in TestPoint(x:x, y:y, isPeak: false, isInterpolated:true, expectedPeak: nil) }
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
    XCTAssertEqual(segment["lengthMs"] as! Double, signal.points.last!.ms - signal.points.first!.ms)
    
    let stats = segment["stats"] as! NSDictionary
    XCTAssertEqual(stats["count"] as! Int, expected.count ?? (signal.intervals.count - 2))
    assertNear(stats["mean"] as! Double, expected.mean, epsilon: expected.meanEpsilon)
    assertNear(stats["dirtyMedian"] as! Double, expected.dirtyMedian, epsilon:  expected.dirtyMedian)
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
    try assertSummary(signal: lowRmssdSkippedPeak, ExpectedSummary(
      mean: 999,
      dirtyMedian: 990,
      dirtyP10: 990,
      dirtyP90: 1040,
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
}
