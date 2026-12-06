// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
@testable import CameraHeartRate

/// A pulse train sampled at `fps`: one smooth bump per entry in `peaksMs`.
///
/// Each bump rises over `riseMs` and decays over `decayMs` (half-Gaussian on each side), so
/// `riseMs < decayMs` gives the fast-rise / slow-decay shape of a real pulse.
func pulseTrain(
  peaksMs: [Double], fps: Double, durationMs: Double,
  amplitudes: [Double]? = nil, riseMs: Double = 80, decayMs: Double = 80, offset: Double = 0
) -> [TestPoint] {
  let count = Int(durationMs * fps / 1000)
  return (0..<count).map { i in
    let t = Double(i) * 1000 / fps
    var y = offset
    for (k, p) in peaksMs.enumerated() {
      let sigma = t < p ? riseMs : decayMs
      let d = (t - p) / sigma
      if abs(d) < 6 {
        y += (amplitudes?[k % amplitudes!.count] ?? 1) * exp(-d * d / 2)
      }
    }
    return TestPoint(timeMs: t, value: y, isPeak: false, isInterpolated: false, expectedPeak: nil)
  }
}

/// Peak times (ms) every `intervalMs`, starting at `firstMs` and staying `marginMs` clear of the end.
func regularPeaks(intervalMs: Double, firstMs: Double = 1000, durationMs: Double, marginMs: Double = 1000) -> [Double] {
  Array(stride(from: firstMs, through: durationMs - marginMs, by: intervalMs))
}

func freshInterpolator() -> SampleInterpolator<TestPoint, CubicSplineInterpolator> {
  SampleInterpolator(
    interpolator: CubicSplineInterpolator(boundary: .natural),
    create: { x, y in TestPoint(timeMs: x, value: y, isPeak: false, isInterpolated: true, expectedPeak: nil) }
  )
}

/// The first segment's stats from a `summarize` result.
func firstSegmentStats(_ summary: NSDictionary) -> NSDictionary? {
  guard let segments = summary["segments"] as? [NSDictionary] else { return nil }
  return segments.first?["stats"] as? NSDictionary
}

/// Sinks a synchronous publisher and returns everything it emitted.
func collectSync<P: Publisher>(_ p: P) -> [P.Output] where P.Failure == Never {
  var out = [P.Output]()
  let c = p.sink { out.append($0) }
  c.cancel()
  return out
}

import Combine
