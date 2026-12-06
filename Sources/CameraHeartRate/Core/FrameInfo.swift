// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation

/// Per-frame colour statistics for a camera frame (or any other optical sensor sample).
public struct ColorStat {
  /// The frame's mean colour, each channel 0–1.
  public let mean : RGBA

  /// The darkest to brightest pixel value in each channel, 0–255.
  public let red : ClosedRange<UInt8>
  public let green : ClosedRange<UInt8>
  public let blue : ClosedRange<UInt8>
  /// The darkest to brightest pixel brightness, `(r + g + b) / 3`, 0–255.
  public let brightness : ClosedRange<UInt8>

  public init(mean: RGBA, red: ClosedRange<UInt8>, green: ClosedRange<UInt8>, blue: ClosedRange<UInt8>,
              brightness: ClosedRange<UInt8>) {
    self.mean = mean
    self.red = red
    self.green = green
    self.blue = blue
    self.brightness = brightness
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
