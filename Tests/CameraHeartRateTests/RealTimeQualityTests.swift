// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
import Combine
@testable import CameraHeartRate

final class RealTimeQualityTests: XCTestCase {
  private let fps = 30.0

  private let goodFrame = ColorStat(rgb: RGBA(red: 0.85, green: 0.05, blue: 0.05, alpha: 1),
                                    minR: 210, maxR: 225, minG: 10, maxG: 15, minB: 10, maxB: 15, minV: 75, maxV: 85)
  private let whiteFlash = ColorStat(rgb: RGBA(red: 0.9, green: 0.85, blue: 0.85, alpha: 1),
                                     minR: 225, maxR: 235, minG: 215, maxG: 222, minB: 215, maxB: 222, minV: 210, maxV: 230)

  /// `seconds` of a 60 bpm signal whose frames, each second, are `whitePerSecond` white flashes and the rest good.
  private func run(seconds: Int, whitePerSecond: Int) throws -> [(DetectorSuggestion, Double)] {
    let count = seconds * Int(fps)
    let signal = (0..<count).map { i in
      TestPoint(timeMs: Double(i) * 1000 / fps, value: 0, isPeak: i % Int(fps) == 15, isInterpolated: false, expectedPeak: nil)
    }
    let frames = (0..<count).map { i in
      FrameInfo(colorStat: i % Int(fps) < whitePerSecond ? whiteFlash : goodFrame, timeMs: Double(i) * 1000 / fps)
    }
    let quality = realTimeQuality(signal: signal.publisher.eraseToAnyPublisher(), signalFPS: fps,
                                  frameInfo: frames.publisher.eraseToAnyPublisher(), frameInfoFPS: fps)
    let result = quality.collectBlocking(timeout: .now() + 5)
    return try XCTUnwrap(result?.0, "realTimeQuality did not complete")
  }

  func testEveryReadingIsDeliveredForRecordedInput() throws {
    try skipKnownBug("realTimeQuality throttles onto the main queue, so recorded input never completes off it")
    let readings = try run(seconds: 30, whitePerSecond: 0)
    // a reading every 2 s once 6 s of intervals are available
    XCTAssertGreaterThanOrEqual(readings.count, 10)
    XCTAssertTrue(readings.allSatisfy { $0.1 == 1 }, "\(readings)")
  }

  func testSuggestionIsTheMostCommonOneInEachSecond() throws {
    try skipKnownBug("realTimeQuality throttles onto the main queue, and reports the least common suggestion")
    let readings = try run(seconds: 10, whitePerSecond: 1)
    XCTAssertFalse(readings.isEmpty)
    XCTAssertTrue(readings.allSatisfy { $0.0 == DetectorSuggestion.none }, "one white frame in 30 should not drive the hint: \(readings.map(\.0))")

    let mostlyWhite = try run(seconds: 10, whitePerSecond: 20)
    XCTAssertTrue(mostlyWhite.allSatisfy { $0.0 == .pressHarder }, "\(mostlyWhite.map(\.0))")
  }

  func testTiedSecondsPreferNoSuggestion() throws {
    try skipKnownBug("realTimeQuality throttles onto the main queue, and breaks ties arbitrarily")
    for _ in 0..<5 {
      let readings = try run(seconds: 10, whitePerSecond: 15)
      XCTAssertTrue(readings.allSatisfy { $0.0 == DetectorSuggestion.none }, "\(readings.map(\.0))")
    }
  }
}
