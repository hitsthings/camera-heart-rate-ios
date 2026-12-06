// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
@testable import CameraHeartRate

final class DetectorSuggestionTests: XCTestCase {

  /// `rgb` is the 0–1 frame average; the min/max values are raw 0–255 pixels.
  private func stat(
    r: Double, g: Double, b: Double,
    rRange: ClosedRange<UInt8>, gRange: ClosedRange<UInt8>, bRange: ClosedRange<UInt8>,
    vRange: ClosedRange<UInt8>
  ) -> ColorStat {
    ColorStat(
      rgb: RGBA(red: r, green: g, blue: b, alpha: 1),
      minR: rRange.lowerBound, maxR: rRange.upperBound,
      minG: gRange.lowerBound, maxG: gRange.upperBound,
      minB: bRange.lowerBound, maxB: bRange.upperBound,
      minV: vRange.lowerBound, maxV: vRange.upperBound
    )
  }

  func testWellCoveredRedFrameNeedsNoAdjustment() {
    let s = stat(r: 0.85, g: 0.05, b: 0.05,
                 rRange: 210...225, gRange: 10...15, bRange: 10...15, vRange: 75...85)
    XCTAssertEqual(detectorSuggestion(for: s), DetectorSuggestion.none)
  }

  func testUniformWhiteFlashSuggestsPressHarder() {
    // Uniform, bright, near-white frame: torch light reaching the sensor directly.
    let s = stat(r: 0.9, g: 0.85, b: 0.85,
                 rRange: 225...235, gRange: 215...222, bRange: 215...222, vRange: 210...230)
    XCTAssertEqual(detectorSuggestion(for: s), .pressHarder)
  }

  func testJustBelowWhiteThresholdIsNotTreatedAsWhite() {
    // 0.58 ≈ 148/255 — below the 150/255 "whiteish" cutoff on every channel.
    let s = stat(r: 0.58, g: 0.58, b: 0.58,
                 rRange: 145...150, gRange: 145...150, bRange: 145...150, vRange: 140...155)
    XCTAssertNotEqual(detectorSuggestion(for: s), .pressHarder)
  }

  func testStrongRedWithYellowishCastSuggestsPressLighter() {
    // Uniform frame, red above 200/255 with green bleeding through: finger pressed too hard.
    let s = stat(r: 0.9, g: 0.4, b: 0.1,
                 rRange: 225...235, gRange: 98...104, bRange: 24...28, vRange: 115...125)
    XCTAssertEqual(detectorSuggestion(for: s), .pressLighter)
  }

  func testRedBelowSignificantThresholdDoesNotSuggestPressLighter() {
    // Same cast but red 0.75 ≈ 191/255, under the 200/255 cutoff.
    let s = stat(r: 0.75, g: 0.4, b: 0.1,
                 rRange: 205...210, gRange: 98...104, bRange: 24...28, vRange: 105...115)
    XCTAssertEqual(detectorSuggestion(for: s), DetectorSuggestion.none)
  }

  func testNoRedPixelsSuggestsCoveringCamera() {
    let s = stat(r: 0.3, g: 0.05, b: 0.05,
                 rRange: 70...80, gRange: 10...15, bRange: 10...15, vRange: 30...35)
    XCTAssertEqual(detectorSuggestion(for: s), .coverWholeCamera)
  }

  func testInvertedRangesDoNotCrash() throws {
    try skipKnownBug("colour ranges are UInt8, so an inverted (min > max) range traps")
    // e.g. statistics over an empty region: min 255, max 0
    let s = ColorStat(rgb: RGBA(red: 0, green: 0, blue: 0, alpha: 1),
                      minR: 255, maxR: 0, minG: 255, maxG: 0, minB: 255, maxB: 0, minV: 255, maxV: 0)
    XCTAssertEqual(detectorSuggestion(for: s), .coverWholeCamera)
  }
}
