// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

//
//  TestSignals.swift
//  In8UnitTests
//
//  Created by Adam Ahmed on 2/11/21.
//

import Foundation
@testable import CameraHeartRate

struct TestPoint : SignalSample & PeakAware & InterpolationAware {
  var timeMs: Double
  var value: Double
  var isPeak: Bool
  var isInterpolated: Bool
  
  let expectedPeak: Bool?
  
  mutating func setPeak() {
    self.isPeak = true
  }
}

struct TestSignal {
  var points: [TestPoint]
  var intervals: [Double]
  var badIndexes: [Int]
}

fileprivate func makeSignal(intervals: [Int], badIndexes: [Int]) throws -> TestSignal {
  let fps = 30
  let frameMs = 1000 / fps
  let steepness = 1.0
  let lowSignal = 0.1
  let peakSignal = 0.8
  let range = peakSignal - lowSignal
  let rampPoints = 17
  
  var ms = 0
  
  // ramp up
  var points = (0..<rampPoints).map { (i: Int) -> TestPoint in
    let portion = Double(i)/Double(rampPoints)
    let x = Double(frameMs * i)
    let y = lowSignal + range * pow(portion, steepness)
    return TestPoint(timeMs: x, value: y, isPeak: false, isInterpolated: false, expectedPeak: false)
  }
  ms += rampPoints * frameMs
  
  // intervals
  for interval in intervals {
    if interval % frameMs != 0 {
      fatalError("Interval was not a multiple of \(frameMs) - \(interval)")
    }
    let numIntervalPoints = interval / frameMs
    NSLog("Generated pointts for interval \(interval)")
    let intervalPoints = (0..<numIntervalPoints).map { (i: Int) -> TestPoint in
      let portion = Double(i)/Double(numIntervalPoints)
      let x = Double(ms + frameMs * i)
      let y = lowSignal + range * pow(2 * abs(0.5 - portion), steepness)
      return TestPoint(timeMs: x, value: y, isPeak: false, isInterpolated: false, expectedPeak: i == 0)
    }
    points += intervalPoints
    ms += interval
    NSLog("point count: \(points.count), ms: \(ms)")
  }
  
  // ramp down
  points += (0..<rampPoints).map { (i: Int) -> TestPoint in
    let portion = Double(i)/Double(rampPoints)
    let x = Double(ms + frameMs * i)
    let y = lowSignal + range * pow(1 - portion, steepness)
    return TestPoint(timeMs: x, value: y, isPeak: false, isInterpolated: false, expectedPeak: i == 0)
  }
  ms += rampPoints * frameMs
  NSLog("total point count: \(points.count), ms: \(ms)")
  return TestSignal(points: points, intervals: intervals.map { Double($0) }, badIndexes: badIndexes)
}

fileprivate let lowRmssdIntervals = (1...9).map { _ in 990 }
fileprivate let lowRmssdExtraPeaksIntervals = (1...9).map { n in n == 5 || n == 6 ? 594 : 990 }
fileprivate let lowRmssdSkippedPeakIntervals = (1...9).map { n in n == 5 ? 1980 : 990 }

fileprivate let highRmssdIntervals = (1...40).map { n in 1749 - (165 * (n % 6)) }
fileprivate let highRmssdExtraPeaksIntervals = (1...40).map { (n: Int) -> Int in n == 8 || n == 9 ? 825 : 1749 - (165 * (n % 6)) }
fileprivate let highRmssdSkippedPeakIntervals = (1...40).map { (n: Int) -> Int in n == 4 ? 1980 : 1749 - (165 * (n % 6)) }

let lowRmssd = try! makeSignal(intervals: lowRmssdIntervals, badIndexes: [])
let lowRmssdExtraPeaks = try! makeSignal(intervals: lowRmssdExtraPeaksIntervals, badIndexes: [4, 5])
let lowRmssdSkippedPeak = try! makeSignal(intervals: lowRmssdSkippedPeakIntervals, badIndexes: [4])

let highRmssd = try! makeSignal(intervals: highRmssdIntervals, badIndexes: [])
let highRmssdExtraPeaks = try! makeSignal(intervals: highRmssdExtraPeaksIntervals, badIndexes: [7, 8])
let highRmssdSkippedPeak = try! makeSignal(intervals: highRmssdSkippedPeakIntervals, badIndexes: [3])
