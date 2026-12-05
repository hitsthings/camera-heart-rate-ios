// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
import Foundation
@testable import CameraHeartRate

/// Behavioural specification for the Butterworth band-pass filter.
///
/// These check properties any correct Butterworth band-pass has (unity passband gain,
/// −3 dB at the cutoffs, steep roll-off outside the band), independent of how the
/// filter is implemented, so they can validate a reimplementation.
final class ButterworthBandPassTests: XCTestCase {
  private let sampleHz = 30.0
  private let bottomHz = 0.5
  private let topHz = 4.0
  private let numSections = 2 // two biquad sections per side: 4th-order low-pass and high-pass

  /// Peak output amplitude for a unit-amplitude sine once the filter has settled.
  private func gain(atHz hz: Double, seconds: Double = 200) -> Double {
    #if BUTTERWORTH_AVAILABLE
    let filter = ButterworthBandPass(bottomHz: bottomHz, topHz: topHz, numSections: numSections, sampleHz: sampleHz)
    let count = Int(seconds * sampleHz)
    let input = (0..<count).map { sin(2 * .pi * hz * Double($0) / sampleHz) }
    let output = filter.receive(input)
    // measure over the last quarter, well after start-up transients have decayed
    return output.suffix(count / 4).map(abs).max()!
    #else
    return .nan
    #endif
  }

  override func setUpWithError() throws {
    #if !BUTTERWORTH_AVAILABLE
    throw XCTSkip("Butterworth band-pass filter is being reimplemented; enable these tests once it exists.")
    #endif
  }

  func testRemovesConstantOffset() {
    #if BUTTERWORTH_AVAILABLE
    let filter = ButterworthBandPass(bottomHz: bottomHz, topHz: topHz, numSections: numSections, sampleHz: sampleHz)
    let out = filter.receive([Double](repeating: 1, count: 300))
    XCTAssertEqual(out.last!, 0, accuracy: 1e-3, "a band-pass filter should remove a constant offset")
    #endif
  }

  func testPassbandIsUnityGain() {
    // geometric centre of the band and a typical resting heart rate (72 bpm)
    for hz in [sqrt(bottomHz * topHz), 1.2] {
      XCTAssertEqual(gain(atHz: hz), 1, accuracy: 0.05, "passband gain at \(hz) Hz")
    }
  }

  func testCutoffsAreMinus3dB() {
    XCTAssertEqual(gain(atHz: bottomHz), 1 / sqrt(2), accuracy: 0.05, "gain at the low cutoff")
    XCTAssertEqual(gain(atHz: topHz), 1 / sqrt(2), accuracy: 0.05, "gain at the high cutoff")
  }

  func testStopbandIsAttenuated() {
    XCTAssertLessThan(gain(atHz: 0.1, seconds: 600), 0.01, "slow baseline drift (0.1 Hz) should be removed")
    XCTAssertLessThan(gain(atHz: 10), 0.05, "high-frequency noise (10 Hz) should be removed")
  }
}
