// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

@_exported import CameraHeartRate
import CoreVideo

/// Core Video pixel buffers, as cameras and video decoders deliver them, are read directly.
/// Packed 32-bit BGRA, RGBA and ARGB buffers are supported; other formats (such as planar YUV)
/// report no layout and are counted as dropped frames.
extension CVBuffer: PixelFrame {
  public var width: Int { CVPixelBufferGetWidth(self) }
  public var height: Int { CVPixelBufferGetHeight(self) }
  public var bytesPerRow: Int { CVPixelBufferGetBytesPerRow(self) }

  public var layout: PixelLayout? {
    guard !CVPixelBufferIsPlanar(self) else { return nil }
    switch CVPixelBufferGetPixelFormatType(self) {
    case kCVPixelFormatType_32BGRA: return .bgra8
    case kCVPixelFormatType_32RGBA: return .rgba8
    case kCVPixelFormatType_32ARGB: return .argb8
    default: return nil
    }
  }

  public func withPixelBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    CVPixelBufferLockBaseAddress(self, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(self, .readOnly) }
    let base = CVPixelBufferGetBaseAddress(self)
    let count = base == nil ? 0 : bytesPerRow * height
    return try body(UnsafeRawBufferPointer(start: base, count: count))
  }
}
