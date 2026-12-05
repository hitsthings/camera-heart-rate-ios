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

class SignalQualityTests: XCTestCase {

  override func setUpWithError() throws {
      // Put setup code here. This method is called before the invocation of each test method in the class.
  }

  override func tearDownWithError() throws {
      // Put teardown code here. This method is called after the invocation of each test method in the class.
  }

  fileprivate struct Quality {
    var quality: Double
    var goodCount: Int
    var badCount: Int
    var missingCount: Int
    var decentMedian: Double
    var decentP10: Double
    var decentP90: Double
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
  fileprivate func assertQuality(signal: TestSignal, _ expectedInfo : Quality) throws {
    let duration = signal.intervals.reduce(0, { $0 + $1 })
    let qualityInfo = determineSegmentQuality(
      SegmentIntervals(startMs: 0, endMs: duration + 1000, firstPeakMs: 500, lastPeakMs : duration + 500, signal.intervals)
    )
    XCTAssertEqual(qualityInfo.quality, expectedInfo.quality)
    XCTAssertEqual(qualityInfo.count, signal.intervals.count)
    XCTAssertEqual(qualityInfo.goodCount, expectedInfo.goodCount)
    XCTAssertEqual(qualityInfo.badCount, expectedInfo.badCount)
    XCTAssertEqual(qualityInfo.missingCount, expectedInfo.missingCount)
    XCTAssertEqual(qualityInfo.decentMedian, expectedInfo.decentMedian)
    XCTAssertEqual(qualityInfo.decentP10, expectedInfo.decentP10)
    XCTAssertEqual(qualityInfo.decentP90, expectedInfo.decentP90)
    XCTAssertEqual(qualityInfo.processedIntervals, processed(signal.intervals, signal.badIndexes))
  }
  
  func testLowRmssd() throws {
    try assertQuality(signal: lowRmssd, Quality(
      quality: 1,
      goodCount: 7,
      badCount: 0,
      missingCount: 0,
      decentMedian: 990,
      decentP10: 990,
      decentP90: 990
    ))
  }

  func testLowRmssdExtraPeaks() throws {
    try assertQuality(signal: lowRmssdExtraPeaks, Quality(
      quality: 0.7142857142857143,
      goodCount: 5,
      badCount: 2,
      missingCount: 0,
      decentMedian: 990,
      decentP10: 594,
      decentP90: 990
    ))
  }
  
  func testLowRmssdSkippedPeak() throws {
    try assertQuality(signal: lowRmssdSkippedPeak, Quality(
      quality: 0.8571428571428572,
      goodCount: 6,
      badCount: 1,
      missingCount: 0,
      decentMedian: 990,
      decentP10: 990,
      decentP90: 1980
    ))
  }

  func testHighRmssd() throws {
    try assertQuality(signal: highRmssd, Quality(
      quality: 1,
      goodCount: 38,
      badCount: 0,
      missingCount: 0,
      decentMedian: 1419,
      decentP10: 924,
      decentP90: 1749
    ))
  }
  
  func testHighRmssdExtraPeaks() throws {
    try assertQuality(signal: highRmssdExtraPeaks, Quality(
      quality: 0.9473684210526316,
      goodCount: 36,
      badCount: 2,
      missingCount: 0,
      decentMedian: 1254,
      decentP10: 924,
      decentP90: 1749
    ))
  }
  func testHighRmssdSkippedPeaks() throws {
    try assertQuality(signal: highRmssdSkippedPeak, Quality(
      quality: 0.9736842105263158,
      goodCount: 37,
      badCount: 1,
      missingCount: 0,
      decentMedian: 1419,
      decentP10: 924,
      decentP90: 1749
    ))
  }
}
