// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation

/// How the four bytes of a pixel are ordered in memory (8 bits per channel).
public enum PixelLayout: Equatable {
  /// Blue, green, red, alpha: what iOS cameras deliver as `kCVPixelFormatType_32BGRA`.
  case bgra8
  case rgba8
  case argb8

  var offsets: (r: Int, g: Int, b: Int) {
    switch self {
    case .bgra8: return (2, 1, 0)
    case .rgba8: return (0, 1, 2)
    case .argb8: return (1, 2, 3)
    }
  }
}

/// One image to read colour from, in packed 4-byte-per-pixel memory.
///
/// Conform whatever your capture pipeline produces (the `CameraHeartRateCapture` module conforms
/// `CVPixelBuffer`). The bytes only need to stay valid for the duration of `withPixelBytes`.
public protocol PixelFrame {
  var width: Int { get }
  var height: Int { get }
  /// Bytes from the start of one row to the next; at least `width * 4`, often more for alignment.
  var bytesPerRow: Int { get }
  /// The byte order, or `nil` when the frame is in a format this library cannot read (such as planar YUV).
  var layout: PixelLayout? { get }
  /// Calls `body` with the frame's pixel memory, rows `bytesPerRow` apart.
  func withPixelBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R
}

/// A frame held in an ordinary byte array: handy for tests, recorded data or frames you already copied.
public struct PixelImage: PixelFrame {
  public let width: Int
  public let height: Int
  public let bytesPerRow: Int
  public let pixelLayout: PixelLayout
  public let bytes: [UInt8]

  public init(width: Int, height: Int, bytesPerRow: Int, layout: PixelLayout, bytes: [UInt8]) {
    self.width = width
    self.height = height
    self.bytesPerRow = bytesPerRow
    self.pixelLayout = layout
    self.bytes = bytes
  }

  public var layout: PixelLayout? { pixelLayout }

  public func withPixelBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    try bytes.withUnsafeBytes(body)
  }
}
