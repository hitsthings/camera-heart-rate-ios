// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine

public struct Wavelet {
  public let mother: [Double]
  public let father: [Double]
  // length of mother (wavelet, g) and father (scaling, h)
  public let f: Int
  public init(mother: [Double], father: [Double]) {
    if (mother.count != father.count) {
      fatalError("mother and father must be same length")
    }
    self.mother = mother
    self.father = father
    self.f = mother.count
  }
}


public let symlet4 = Wavelet(
  mother: [
    0,          -0.1071489,  0.04191097, 0.70373907, -1.13665824,  0.42123453,
    0.14031762, -0.0178247, -0.04557035, 0,           0,           0,
    0,           0,          0
  ],
  father: [
    0,           0.04557035, -0.0178247,-0.14031762,  0.42123453,  1.13665824,
    0.70373907, -0.04191097, -0.1071489, 0,           0,           0,
    0,           0,           0
  ]
)
public let haar = Wavelet(
  mother: [0, 1, -1, 0],
  father: [0, 1, 1, 0]
)

/// The wavelet's scaling (low-pass) filter with its zero padding trimmed, scaled to unit DC gain.
fileprivate func normalizedScalingFilter(_ wavelet: Wavelet) -> [Double] {
  let taps = wavelet.father
  guard let first = taps.firstIndex(where: { $0 != 0 }), let last = taps.lastIndex(where: { $0 != 0 }) else {
    return [1]
  }
  let trimmed = Array(taps[first...last])
  let sum = trimmed.reduce(0, +)
  return sum == 0 ? trimmed : trimmed.map { $0 / sum }
}

/// A filter kernel as weights at sample offsets relative to the output sample.
fileprivate typealias Kernel = [Int: Double]

fileprivate func convolve(_ a: Kernel, _ b: Kernel) -> Kernel {
  var out = Kernel()
  for (i, x) in a {
    for (j, y) in b {
      out[i + j, default: 0] += x * y
    }
  }
  return out
}

/// The kernel producing the stationary ("à trous") wavelet approximation at each level 0...maxLevel:
/// level 0 is the signal itself and level j applies the scaling filter dilated by 2^(j-1) to level j-1.
fileprivate func approximationKernels(_ wavelet: Wavelet, maxLevel: Int) -> [Kernel] {
  let h = normalizedScalingFilter(wavelet)
  let centre = (h.count - 1) / 2
  var kernels: [Kernel] = [[0: 1]]
  for level in stride(from: 1, through: maxLevel, by: 1) {
    let step = 1 << (level - 1)
    var dilated = Kernel()
    for (k, w) in h.enumerated() {
      dilated[(k - centre) * step, default: 0] += w
    }
    kernels.append(convolve(kernels[level - 1], dilated))
  }
  return kernels
}

/// Band-limits the signal to the wavelet detail levels in `levelsOfInterest`.
///
/// Uses the stationary (undecimated, "à trous") wavelet transform, so there is one output per input
/// point and the output stays aligned with it. The sum of the details from level `a` through `b` is
/// the level `a-1` approximation minus the level `b` approximation, so the whole operation is a
/// single linear-phase-ish FIR filter. The signal is extended by repeating its first and last values.
public func waveletRebuild<T: SignalSample, E, P: Publisher>(_ subject: P, wavelet: Wavelet = symlet4, _ levelsOfInterest: ClosedRange<Int> = 3...3) -> AnyPublisher<DerivedSample<T>, E>
where E == P.Failure, P.Output == DerivedSample<T> {
  let minLevel = max(1, levelsOfInterest.lowerBound)
  let maxLevel = max(minLevel, levelsOfInterest.upperBound)
  let approximations = approximationKernels(wavelet, maxLevel: maxLevel)
  var kernel = approximations[minLevel - 1]
  for (offset, w) in approximations[maxLevel] {
    kernel[offset, default: 0] -= w
  }
  let taps = kernel.filter { $0.value != 0 }.sorted { $0.key < $1.key }
  let before = max(0, -(taps.first?.key ?? 0))
  let after = max(0, taps.last?.key ?? 0)

  return centeredWindows(subject, before: before, after: after)
    .map { (window: [DerivedSample<T>], center: Int) -> DerivedSample<T> in
      var y = 0.0
      for (offset, w) in taps {
        let i = min(max(center + offset, 0), window.count - 1)
        y += w * window[i].value
      }
      return window[center].with(value: y)
    }
    .eraseToAnyPublisher()
}
