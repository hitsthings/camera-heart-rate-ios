// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
@testable import CameraHeartRate

/// Builds a packed 4-byte-per-pixel image from a per-pixel colour function.
func makeImage(width: Int, height: Int, layout: PixelLayout = .bgra8, padding: Int = 0,
               _ color: (_ x: Int, _ y: Int) -> (r: UInt8, g: UInt8, b: UInt8)) -> PixelImage {
  let bytesPerRow = width * 4 + padding
  var bytes = [UInt8](repeating: 0xEE, count: bytesPerRow * height)
  for y in 0..<height {
    for x in 0..<width {
      let (r, g, b) = color(x, y)
      let o = y * bytesPerRow + x * 4
      switch layout {
      case .bgra8: bytes[o] = b; bytes[o + 1] = g; bytes[o + 2] = r; bytes[o + 3] = 255
      case .rgba8: bytes[o] = r; bytes[o + 1] = g; bytes[o + 2] = b; bytes[o + 3] = 255
      case .argb8: bytes[o] = 255; bytes[o + 1] = r; bytes[o + 2] = g; bytes[o + 3] = b
      }
    }
  }
  return PixelImage(width: width, height: height, bytesPerRow: bytesPerRow, layout: layout, bytes: bytes)
}

final class ColorStatReducerTests: XCTestCase {

  func testUniformImageGivesItsColourAsMeanMinAndMax() throws {
    for layout in [PixelLayout.bgra8, .rgba8, .argb8] {
      let image = makeImage(width: 40, height: 30, layout: layout) { _, _ in (204, 51, 102) }
      let stat = try XCTUnwrap(ColorStatReducer().colorStat(of: image), "\(layout)")
      XCTAssertEqual(stat.rgb.red, 0.8, accuracy: 1e-9, "\(layout)")
      XCTAssertEqual(stat.rgb.green, 0.2, accuracy: 1e-9, "\(layout)")
      XCTAssertEqual(stat.rgb.blue, 0.4, accuracy: 1e-9, "\(layout)")
      XCTAssertEqual([stat.minR, stat.maxR, stat.minG, stat.maxG, stat.minB, stat.maxB], [204, 204, 51, 51, 102, 102], "\(layout)")
      XCTAssertEqual([stat.minV, stat.maxV], [119, 119], "\(layout): V is (r+g+b)/3")
    }
  }

  func testEveryRowIsSampledNotOnlyTheFirst() throws {
    // first row black, the rest red: the mean must be dominated by red
    let image = makeImage(width: 64, height: 32) { _, y in y == 0 ? (0, 0, 0) : (255, 0, 0) }
    let stat = try XCTUnwrap(ColorStatReducer().colorStat(of: image))
    XCTAssertEqual(stat.rgb.red, 31.0 / 32.0, accuracy: 1e-9)
    XCTAssertEqual([stat.minR, stat.maxR], [0, 255])
  }

  func testRowPaddingIsSkipped() throws {
    let image = makeImage(width: 10, height: 10, padding: 24) { _, _ in (100, 100, 100) }
    let stat = try XCTUnwrap(ColorStatReducer().colorStat(of: image))
    XCTAssertEqual([stat.minR, stat.maxR, stat.minB, stat.maxB], [100, 100, 100, 100], "padding bytes (0xEE) were read as pixels")
  }

  func testRegionOnlyReadsPixelsInsideIt() throws {
    // left half black, right half red
    let image = makeImage(width: 100, height: 50) { x, _ in x < 50 ? (0, 0, 0) : (255, 0, 0) }
    let right = SamplingRegion(x: 0.5, y: 0, width: 0.5, height: 1)
    let stat = try XCTUnwrap(ColorStatReducer(region: right).colorStat(of: image))
    XCTAssertEqual([stat.minR, stat.maxR], [255, 255])

    let centre = try XCTUnwrap(ColorStatReducer(region: .center(fraction: 0.2)).colorStat(of: image))
    XCTAssertEqual(centre.rgb.red, 0.5, accuracy: 1e-9, "the central fifth straddles the edge evenly")
  }

  func testSamplingIsCappedButSpreadAcrossTheRegion() throws {
    // a gradient over the whole frame: a sparse grid spread across it gives about the same mean as reading every pixel
    let image = makeImage(width: 1920, height: 1080) { x, y in (UInt8((x + y) % 256), 0, 0) }
    let sparse = try XCTUnwrap(ColorStatReducer(maxSamplesAcross: 192, maxSamplesDown: 120).colorStat(of: image))
    let dense = try XCTUnwrap(ColorStatReducer(maxSamplesAcross: 1920, maxSamplesDown: 1080).colorStat(of: image))
    XCTAssertEqual(sparse.rgb.red, dense.rgb.red, accuracy: 0.01)
    XCTAssertEqual(ColorStatReducer(maxSamplesAcross: 192, maxSamplesDown: 120).sampleCount(width: 1920, height: 1080), 192 * 120)
    XCTAssertEqual(ColorStatReducer(maxSamplesAcross: 192, maxSamplesDown: 120).sampleCount(width: 1000, height: 100), 167 * 100,
                   "steps round up, so a 1000-wide frame is read every 6th pixel (167 samples), never more than asked")
  }

  func testUnusableFramesGiveNoStat() {
    let empty = PixelImage(width: 0, height: 0, bytesPerRow: 0, layout: .bgra8, bytes: [])
    XCTAssertNil(ColorStatReducer().colorStat(of: empty))
    let short = PixelImage(width: 10, height: 10, bytesPerRow: 40, layout: .bgra8, bytes: [UInt8](repeating: 0, count: 100))
    XCTAssertNil(ColorStatReducer().colorStat(of: short), "fewer bytes than the dimensions need")
    let narrowRows = PixelImage(width: 10, height: 1, bytesPerRow: 20, layout: .bgra8, bytes: [UInt8](repeating: 0, count: 40))
    XCTAssertNil(ColorStatReducer().colorStat(of: narrowRows), "rows shorter than width * 4")
    let unknown = UnknownLayoutFrame()
    XCTAssertNil(ColorStatReducer().colorStat(of: unknown))
    let image = makeImage(width: 10, height: 10) { _, _ in (1, 2, 3) }
    XCTAssertNil(ColorStatReducer(region: SamplingRegion(x: 0.95, y: 0, width: 0.01, height: 1)).colorStat(of: image),
                 "a region narrower than one pixel")
  }
}

private struct UnknownLayoutFrame: PixelFrame {
  var width: Int { 1 }
  var height: Int { 1 }
  var bytesPerRow: Int { 4 }
  var layout: PixelLayout? { nil }
  func withPixelBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
    try [UInt8](repeating: 0, count: 4).withUnsafeBytes(body)
  }
}
