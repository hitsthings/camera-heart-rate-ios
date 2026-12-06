// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation

/// Digital Butterworth filters built as cascades of second-order sections (biquads).
///
/// Each filter of order `2 * numSections` is designed from the analog Butterworth
/// prototype, whose poles lie evenly spaced on the left half of the unit circle. Each
/// conjugate pole pair becomes one biquad with quality factor
/// `Q_k = 1 / (2 sin((2k + 1)π / (4 * numSections)))`, discretised with the bilinear
/// transform and the cutoff pre-warped (`K = tan(π fc / fs)`), so the digital filter
/// is exactly −3 dB at the requested cutoff and maximally flat in the passband.

/// One second-order IIR section in transposed direct form II.
struct Biquad {
  let b0, b1, b2, a1, a2: Double
  private var s1 = 0.0
  private var s2 = 0.0

  init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double) {
    self.b0 = b0; self.b1 = b1; self.b2 = b2
    self.a1 = a1; self.a2 = a2
  }

  mutating func receive(_ x: Double) -> Double {
    let y = b0 * x + s1
    s1 = b1 * x - a1 * y + s2
    s2 = b2 * x - a2 * y
    return y
  }
}

enum ButterworthKind { case lowPass, highPass }

/// The biquads of a Butterworth low- or high-pass filter of order `2 * numSections`.
///
/// Configurations with nothing to filter give no sections (an identity filter) instead of failing,
/// since they can come from runtime values such as a dropped frame rate: fewer than one section,
/// a low-pass cutoff at or above the Nyquist frequency, or a high-pass cutoff at or below 0 Hz.
func butterworthSections(_ kind: ButterworthKind, cutoffHz: Double, numSections: Int, sampleHz: Double) -> [Biquad] {
  precondition(sampleHz > 0 && sampleHz.isFinite, "sample rate must be positive")
  precondition(!cutoffHz.isNaN, "cutoff must be a number")
  guard numSections >= 1 else { return [] }
  switch kind {
  case .lowPass:
    precondition(cutoffHz > 0, "low-pass cutoff \(cutoffHz) Hz must be above 0 Hz")
    if cutoffHz >= sampleHz / 2 { return [] }
  case .highPass:
    precondition(cutoffHz < sampleHz / 2, "high-pass cutoff \(cutoffHz) Hz must be below the Nyquist frequency \(sampleHz / 2) Hz")
    if cutoffHz <= 0 { return [] }
  }

  let order = 2 * numSections
  let k = tan(Double.pi * cutoffHz / sampleHz)
  let k2 = k * k
  return (0..<numSections).map { i in
    let q = 1 / (2 * sin(Double(2 * i + 1) * Double.pi / Double(2 * order)))
    let norm = 1 / (1 + k / q + k2)
    let a1 = 2 * (k2 - 1) * norm
    let a2 = (1 - k / q + k2) * norm
    switch kind {
    case .lowPass:
      let b0 = k2 * norm
      return Biquad(b0: b0, b1: 2 * b0, b2: b0, a1: a1, a2: a2)
    case .highPass:
      return Biquad(b0: norm, b1: -2 * norm, b2: norm, a1: a1, a2: a2)
    }
  }
}

/// A Butterworth low-pass filter of order `2 * numSections`, with unity gain at DC
/// and −3 dB at `cutoffHz`. A cutoff at or above the Nyquist frequency, or `numSections < 1`,
/// passes the input through unchanged.
public final class ButterworthLowPass: Filter {
  private var sections: [Biquad]

  public init(cutoffHz: Double, numSections: Int, sampleHz: Double) {
    sections = butterworthSections(.lowPass, cutoffHz: cutoffHz, numSections: numSections, sampleHz: sampleHz)
  }

  public func receive(_ input: Double) -> Double {
    var y = input
    for i in sections.indices { y = sections[i].receive(y) }
    return y
  }
}

/// A Butterworth high-pass filter of order `2 * numSections`, with unity gain at the
/// Nyquist frequency and −3 dB at `cutoffHz`. A cutoff at or below 0 Hz, or `numSections < 1`,
/// passes the input through unchanged.
public final class ButterworthHighPass: Filter {
  private var sections: [Biquad]

  public init(cutoffHz: Double, numSections: Int, sampleHz: Double) {
    sections = butterworthSections(.highPass, cutoffHz: cutoffHz, numSections: numSections, sampleHz: sampleHz)
  }

  public func receive(_ input: Double) -> Double {
    var y = input
    for i in sections.indices { y = sections[i].receive(y) }
    return y
  }
}

/// A Butterworth band-pass filter: a low-pass at `topHz` followed by a high-pass at
/// `bottomHz`, each of order `2 * numSections`. Suited to bands that are wide relative to
/// their centre (such as 0.5–4 Hz for a pulse), where the two edges barely interact.
///
/// Each edge degrades like the filter behind it: `bottomHz <= 0` leaves only the low-pass, and
/// `topHz` at or above the Nyquist frequency leaves only the high-pass.
public final class ButterworthBandPass: Filter {
  public let lowPass: ButterworthLowPass
  public let highPass: ButterworthHighPass

  public init(bottomHz: Double, topHz: Double, numSections: Int, sampleHz: Double) {
    lowPass = ButterworthLowPass(cutoffHz: topHz, numSections: numSections, sampleHz: sampleHz)
    highPass = ButterworthHighPass(cutoffHz: bottomHz, numSections: numSections, sampleHz: sampleHz)
  }

  public func receive(_ input: Double) -> Double {
    highPass.receive(lowPass.receive(input))
  }
}
