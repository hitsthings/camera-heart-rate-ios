// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation

/// Per-frame colour statistics for a camera frame (or any other optical sensor sample).
public struct ColorStat {
  // 0.0 - 1.0 RGB values
  public let rgb : RGBA

  // 0 - 255 pixel values
  public let minR : UInt8
  public let maxR : UInt8

  public let minG : UInt8
  public let maxG : UInt8

  public let minB : UInt8
  public let maxB : UInt8

  // max of (r+g+b)/3
  public let minV : UInt8
  public let maxV : UInt8

  public init(rgb: RGBA, minR: UInt8, maxR: UInt8, minG: UInt8, maxG: UInt8, minB: UInt8, maxB: UInt8, minV: UInt8, maxV: UInt8) {
    self.rgb = rgb
    self.minR = minR
    self.maxR = maxR
    self.minG = minG
    self.maxG = maxG
    self.minB = minB
    self.maxB = maxB
    self.minV = minV
    self.maxV = maxV
  }
}

public struct FrameInfo {
  public let colorStat : ColorStat

  /// Milliseconds since the session's first frame.
  public let timeMs : Double

  public init(colorStat: ColorStat, timeMs: Double) {
    self.colorStat = colorStat
    self.timeMs = timeMs
  }
}

public struct DroppedFrameInfo {
  /// Milliseconds since the session's first frame.
  public let timeMs : Double

  public init(timeMs: Double) {
    self.timeMs = timeMs
  }
}
