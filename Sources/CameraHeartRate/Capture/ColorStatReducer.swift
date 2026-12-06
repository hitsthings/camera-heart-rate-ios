// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation

/// The part of a frame to read, as fractions (0...1) of its width and height from the top-left corner.
public struct SamplingRegion: Equatable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  /// The whole frame.
  public static let whole = SamplingRegion(x: 0, y: 0, width: 1, height: 1)

  /// A centred box covering `fraction` of the width and of the height.
  public static func center(fraction: Double) -> SamplingRegion {
    SamplingRegion(x: (1 - fraction) / 2, y: (1 - fraction) / 2, width: fraction, height: fraction)
  }

  /// The pixel columns or rows covered along one side of `size` pixels, rounded to the nearest pixel.
  fileprivate static func span(_ start: Double, _ length: Double, of size: Int) -> Range<Int> {
    let lower = Swift.min(size, Swift.max(0, Int((start * Double(size)).rounded())))
    let upper = Swift.min(size, Swift.max(lower, Int(((start + length) * Double(size)).rounded())))
    return lower..<upper
  }
}

/// Reduces a frame to the colour statistics the detector works from: the mean of each channel, and
/// the darkest and brightest value of each channel and of brightness (`V`, the mean of R, G and B).
///
/// Frames are read on an even grid of at most `maxSamplesAcross` by `maxSamplesDown` pixels over the
/// sampling region, which keeps the cost per frame fixed whatever the camera's resolution. The
/// defaults read every 10th pixel of a 1920 × 1080 frame in each direction.
public struct ColorStatReducer {
  public var region: SamplingRegion
  public var maxSamplesAcross: Int
  public var maxSamplesDown: Int

  public init(region: SamplingRegion = .whole, maxSamplesAcross: Int = 192, maxSamplesDown: Int = 120) {
    precondition(maxSamplesAcross > 0 && maxSamplesDown > 0, "need at least one sample in each direction")
    self.region = region
    self.maxSamplesAcross = maxSamplesAcross
    self.maxSamplesDown = maxSamplesDown
  }

  /// The grid step along one side: the smallest whole step that keeps the samples within `maxSamples`.
  private static func step(_ span: Int, _ maxSamples: Int) -> Int {
    Swift.max(1, (span + maxSamples - 1) / maxSamples)
  }

  private func grid(width: Int, height: Int) -> (columns: StrideTo<Int>, rows: StrideTo<Int>) {
    let xs = SamplingRegion.span(region.x, region.width, of: width)
    let ys = SamplingRegion.span(region.y, region.height, of: height)
    return (stride(from: xs.lowerBound, to: xs.upperBound, by: Self.step(xs.count, maxSamplesAcross)),
            stride(from: ys.lowerBound, to: ys.upperBound, by: Self.step(ys.count, maxSamplesDown)))
  }

  /// How many pixels are read from a frame of this size.
  public func sampleCount(width: Int, height: Int) -> Int {
    let (columns, rows) = grid(width: width, height: height)
    return columns.reduce(0) { n, _ in n + 1 } * rows.reduce(0) { n, _ in n + 1 }
  }

  /// The colour statistics of `frame`, or `nil` when it cannot be read: an unknown layout, too few
  /// bytes for its dimensions, or a sampling region that covers no whole pixel.
  public func colorStat<F: PixelFrame>(of frame: F) -> ColorStat? {
    let width = frame.width, height = frame.height, rowBytes = frame.bytesPerRow
    guard let layout = frame.layout, width > 0, height > 0, rowBytes >= width * 4 else { return nil }
    let (columns, rows) = grid(width: width, height: height)
    let (ro, go, bo) = layout.offsets

    return frame.withPixelBytes { bytes -> ColorStat? in
      guard bytes.count >= rowBytes * (height - 1) + width * 4 else { return nil }
      var sumR = 0, sumG = 0, sumB = 0, count = 0
      var minR = UInt8.max, maxR = UInt8.min, minG = UInt8.max, maxG = UInt8.min
      var minB = UInt8.max, maxB = UInt8.min, minV = UInt8.max, maxV = UInt8.min
      for row in rows {
        let rowStart = row * rowBytes
        for column in columns {
          let o = rowStart + column * 4
          let r = bytes[o + ro], g = bytes[o + go], b = bytes[o + bo]
          sumR += Int(r); sumG += Int(g); sumB += Int(b)
          minR = Swift.min(minR, r); maxR = Swift.max(maxR, r)
          minG = Swift.min(minG, g); maxG = Swift.max(maxG, g)
          minB = Swift.min(minB, b); maxB = Swift.max(maxB, b)
          let v = UInt8((Int(r) + Int(g) + Int(b)) / 3)
          minV = Swift.min(minV, v); maxV = Swift.max(maxV, v)
          count += 1
        }
      }
      guard count > 0 else { return nil }
      let scale = 255 * Double(count)
      return ColorStat(
        rgb: RGBA(red: Double(sumR) / scale, green: Double(sumG) / scale, blue: Double(sumB) / scale, alpha: 1),
        minR: minR, maxR: maxR, minG: minG, maxG: maxG, minB: minB, maxB: maxB, minV: minV, maxV: maxV
      )
    }
  }
}
