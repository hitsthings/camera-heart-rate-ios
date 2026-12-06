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
  private let lowHz = 0.5
  private let highHz = 4.0
  private let sections = 2 // two biquad sections per side: 4th-order low-pass and high-pass

  /// Peak output amplitude for a unit-amplitude sine once the filter has settled.
  private func gain(atHz hz: Double, seconds: Double = 200) -> Double {
    let filter = ButterworthBandPass(lowHz: lowHz, highHz: highHz, sections: sections, sampleHz: sampleHz)
    let count = Int(seconds * sampleHz)
    let input = (0..<count).map { sin(2 * .pi * hz * Double($0) / sampleHz) }
    let output = filter.receive(input)
    // measure over the last quarter, well after start-up transients have decayed
    return output.suffix(count / 4).map(abs).max()!
  }

  func testRemovesConstantOffset() {
    let filter = ButterworthBandPass(lowHz: lowHz, highHz: highHz, sections: sections, sampleHz: sampleHz)
    let out = filter.receive([Double](repeating: 1, count: 300))
    XCTAssertEqual(out.last!, 0, accuracy: 1e-3, "a band-pass filter should remove a constant offset")
  }

  func testPassbandIsUnityGain() {
    // geometric centre of the band and a typical resting heart rate (72 bpm)
    for hz in [sqrt(lowHz * highHz), 1.2] {
      XCTAssertEqual(gain(atHz: hz), 1, accuracy: 0.05, "passband gain at \(hz) Hz")
    }
  }

  func testCutoffsAreMinus3dB() {
    XCTAssertEqual(gain(atHz: lowHz), 1 / sqrt(2), accuracy: 0.05, "gain at the low cutoff")
    XCTAssertEqual(gain(atHz: highHz), 1 / sqrt(2), accuracy: 0.05, "gain at the high cutoff")
  }

  func testStopbandIsAttenuated() {
    XCTAssertLessThan(gain(atHz: 0.1, seconds: 600), 0.01, "slow baseline drift (0.1 Hz) should be removed")
    XCTAssertLessThan(gain(atHz: 10), 0.05, "high-frequency noise (10 Hz) should be removed")
  }

  /// Settled peak gain of an arbitrary band-pass configuration.
  private func gain(_ filter: ButterworthBandPass, hz: Double, sampleHz: Double) -> Double {
    let count = Int(200 * sampleHz)
    let output = filter.receive((0..<count).map { sin(2 * .pi * hz * Double($0) / sampleHz) })
    return output.suffix(count / 4).map(abs).max()!
  }

  func testDegenerateConfigurationsDegradeInsteadOfCrashing() {
    // top edge at or above Nyquist (e.g. a low-light frame-rate drop): low-pass is skipped
    XCTAssertEqual(gain(ButterworthBandPass(lowHz: 0.1, highHz: 10, sections: 1, sampleHz: 20), hz: 1.2, sampleHz: 20), 1, accuracy: 0.05)
    XCTAssertEqual(gain(ButterworthBandPass(lowHz: 0.5, highHz: 4, sections: 2, sampleHz: 7), hz: 1.2, sampleHz: 7), 1, accuracy: 0.05)
    // bottom edge at 0: high-pass is skipped
    XCTAssertEqual(gain(ButterworthBandPass(lowHz: 0, highHz: 4, sections: 2, sampleHz: 30), hz: 1.2, sampleHz: 30), 1, accuracy: 0.05)
    // no sections: identity
    let identity = ButterworthBandPass(lowHz: 0.5, highHz: 4, sections: 0, sampleHz: 30)
    XCTAssertEqual(identity.receive([1, 2, 3]), [1, 2, 3])
  }
}
