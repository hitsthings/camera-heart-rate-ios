// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import CoreGraphics
import CoreText
import CameraHeartRateCapture

/// Draws one moment of a `Recording`. Layout is in an 800 × 450 canvas, scaled to the output width,
/// with the origin at the top left.
struct Renderer {
  let recording: Recording
  /// Seconds of signal visible at once.
  var windowSeconds: Double = 8

  static let canvas = CGSize(width: 800, height: 450)

  private let background = CGColor(srgbRed: 0.06, green: 0.07, blue: 0.09, alpha: 1)
  private let panel = CGColor(srgbRed: 0.10, green: 0.11, blue: 0.14, alpha: 1)
  private let grid = CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.07)
  private let text = CGColor(srgbRed: 0.93, green: 0.94, blue: 0.96, alpha: 1)
  private let muted = CGColor(srgbRed: 0.58, green: 0.62, blue: 0.69, alpha: 1)
  private let rawColor = CGColor(srgbRed: 0.75, green: 0.78, blue: 0.84, alpha: 1)
  private let pulse = CGColor(srgbRed: 1.0, green: 0.30, blue: 0.37, alpha: 1)
  private let good = CGColor(srgbRed: 0.30, green: 0.76, blue: 0.54, alpha: 1)

  // panels, top-left origin
  private let rawRect = CGRect(x: 20, y: 62, width: 570, height: 100)
  private let filteredRect = CGRect(x: 20, y: 192, width: 570, height: 140)
  private let qualityRect = CGRect(x: 20, y: 362, width: 570, height: 68)
  private let sideX: CGFloat = 612

  /// Draws the recording as it stood at `timeMs`, with the summary card faded in by `summary` (0–1).
  func draw(in ctx: CGContext, timeMs t: Double, summary: Double) {
    ctx.setFillColor(background)
    ctx.fill(CGRect(origin: .zero, size: Self.canvas))

    let windowMs = windowSeconds * 1000
    let window = Swift.max(0, t - windowMs)...Swift.max(windowMs, t)

    drawText("CameraHeartRate", at: CGPoint(x: 20, y: 36), size: 20, bold: true, color: text, in: ctx)
    drawText(String(format: "%.1f s", t / 1000), at: CGPoint(x: 590, y: 36), size: 15, color: muted,
             align: .right, in: ctx)

    // raw signal
    drawPanel(rawRect, title: "Raw signal: each frame's mean colour, one value per frame", in: ctx)
    let raw = recording.raw.filter { window.contains($0.timeMs) && $0.timeMs <= t }
    plot(raw.map { ($0.timeMs, $0.value) }, in: rawRect, xRange: window, color: rawColor, width: 1.5, ctx: ctx)

    // filtered signal and peaks
    drawPanel(filteredRect, title: "Filtered signal and detected beats", in: ctx)
    let signal = recording.signal.filter { window.contains($0.timeMs) && $0.timeMs <= t }
    let yRange = plot(signal.map { ($0.timeMs, $0.value) }, in: filteredRect, xRange: window,
                      color: pulse, width: 2, ctx: ctx)
    if let yRange {
      for peak in signal where peak.isPeak {
        let p = point(peak.timeMs, peak.value, in: filteredRect.insetBy(dx: 0, dy: 10), xRange: window, yRange: yRange)
        // a faint line through the raw panel too, so the beat can be followed back to the frames
        ctx.setStrokeColor(pulse.copy(alpha: 0.25)!)
        ctx.setLineWidth(1)
        ctx.strokeLineSegments(between: [CGPoint(x: p.x, y: rawRect.minY), CGPoint(x: p.x, y: filteredRect.maxY)])
        ctx.setFillColor(text)
        ctx.fillEllipse(in: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9))
        ctx.setStrokeColor(pulse)
        ctx.setLineWidth(2)
        ctx.strokeEllipse(in: CGRect(x: p.x - 4.5, y: p.y - 4.5, width: 9, height: 9))
      }
    }

    // quality
    drawPanel(qualityRect, title: "Signal quality: how regular the beats are, with a finger-placement hint", in: ctx)
    drawQuality(window: window, t: t, in: ctx)

    drawSide(t: t, in: ctx)

    if summary > 0 { drawSummary(alpha: summary, in: ctx) }
  }

  // MARK: panels

  private func drawPanel(_ rect: CGRect, title: String, in ctx: CGContext) {
    drawText(title, at: CGPoint(x: rect.minX, y: rect.minY - 8), size: 12, color: muted, in: ctx)
    ctx.setFillColor(panel)
    ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 8, cornerHeight: 8, transform: nil))
    ctx.fillPath()
  }

  /// Plots `values` across `rect`, scaled to fit their own range; returns that range.
  @discardableResult
  private func plot(_ values: [(Double, Double)], in rect: CGRect, xRange: ClosedRange<Double>,
                    color: CGColor, width: CGFloat, ctx: CGContext) -> ClosedRange<Double>? {
    guard let lo = values.map(\.1).min(), let hi = values.map(\.1).max() else { return nil }
    let pad = Swift.max((hi - lo) * 0.08, 1e-4)
    let yRange = (lo - pad)...(hi + pad)
    let inner = rect.insetBy(dx: 0, dy: 10)
    ctx.saveGState()
    ctx.clip(to: rect)
    ctx.setStrokeColor(color)
    ctx.setLineWidth(width)
    ctx.setLineJoin(.round)
    ctx.addLines(between: values.map { point($0.0, $0.1, in: inner, xRange: xRange, yRange: yRange) })
    ctx.strokePath()
    ctx.restoreGState()
    return yRange
  }

  private func point(_ x: Double, _ y: Double, in rect: CGRect, xRange: ClosedRange<Double>,
                     yRange: ClosedRange<Double>) -> CGPoint {
    let fx = (x - xRange.lowerBound) / (xRange.upperBound - xRange.lowerBound)
    let fy = (y - yRange.lowerBound) / (yRange.upperBound - yRange.lowerBound)
    return CGPoint(x: rect.minX + rect.width * fx, y: rect.maxY - rect.height * fy)
  }

  private func drawQuality(window: ClosedRange<Double>, t: Double, in ctx: CGContext) {
    let inner = qualityRect.insetBy(dx: 0, dy: 8)
    ctx.setStrokeColor(grid)
    ctx.setLineWidth(1)
    let half = point(0, 0.5, in: inner, xRange: window, yRange: 0...1).y
    ctx.strokeLineSegments(between: [CGPoint(x: inner.minX, y: half), CGPoint(x: inner.maxX, y: half)])

    let readings = recording.quality.filter { $0.timeMs <= t }
    guard !readings.isEmpty else {
      drawText("measuring…", at: CGPoint(x: qualityRect.midX, y: qualityRect.midY + 5), size: 13,
               color: muted, align: .center, in: ctx)
      return
    }
    // a step line: each reading holds until the next
    var steps = [CGPoint]()
    for (i, r) in readings.enumerated() {
      let end = i + 1 < readings.count ? readings[i + 1].timeMs : t
      guard end >= window.lowerBound else { continue }
      let q = Swift.min(Swift.max(r.reading.quality, 0), 1)
      steps.append(point(Swift.max(r.timeMs, window.lowerBound), q, in: inner, xRange: window, yRange: 0...1))
      steps.append(point(end, q, in: inner, xRange: window, yRange: 0...1))
    }
    guard let first = steps.first, let last = steps.last else { return }
    ctx.saveGState()
    ctx.clip(to: qualityRect)
    let area = CGMutablePath()
    area.move(to: CGPoint(x: first.x, y: inner.maxY))
    steps.forEach { area.addLine(to: $0) }
    area.addLine(to: CGPoint(x: last.x, y: inner.maxY))
    area.closeSubpath()
    ctx.addPath(area)
    ctx.setFillColor(good.copy(alpha: 0.22)!)
    ctx.fillPath()
    ctx.addLines(between: steps)
    ctx.setStrokeColor(good)
    ctx.setLineWidth(2)
    ctx.strokePath()
    ctx.restoreGState()
  }

  // MARK: the side column

  private func drawSide(t: Double, in ctx: CGContext) {
    // the camera's view, as the mean colour of the latest frame
    drawText("Camera frame", at: CGPoint(x: sideX, y: 54), size: 12, color: muted, in: ctx)
    if let frame = recording.raw.last(where: { $0.timeMs <= t }) {
      ctx.setFillColor(CGColor(srgbRed: frame.red, green: frame.green, blue: frame.blue, alpha: 1))
      ctx.addPath(CGPath(roundedRect: CGRect(x: sideX, y: 62, width: 168, height: 64),
                         cornerWidth: 8, cornerHeight: 8, transform: nil))
      ctx.fillPath()
    }

    // heart rate: the median of the latest beats, so one missed beat doesn't swing it
    drawText("Heart rate", at: CGPoint(x: sideX, y: 158), size: 12, color: muted, in: ctx)
    let recent = recording.beats.filter { $0.timeMs <= t }.compactMap { beat -> Double? in
      guard let interval = beat.intervalMs,
            interval >= minimumHeartBeatDurationMs, interval <= maximumHeartBeatDurationMs else { return nil }
      return 60_000 / interval
    }.suffix(5).sorted()
    let bpm = recent.isEmpty ? "––" : String(format: "%.0f", recent[recent.count / 2])
    drawText(bpm, at: CGPoint(x: sideX, y: 226), size: 60, bold: true, color: text, in: ctx)
    drawText("bpm", at: CGPoint(x: sideX + 4, y: 248), size: 14, color: muted, in: ctx)

    // a heart that beats with each detected peak
    let sinceBeat = recording.beats.last(where: { $0.timeMs <= t }).map { t - $0.timeMs } ?? .infinity
    let glow = sinceBeat < 300 ? 1 - sinceBeat / 300 : 0
    let r = 11 + 5 * glow
    let centre = CGPoint(x: sideX + 150, y: 202)
    ctx.setFillColor(pulse.copy(alpha: 0.35 + 0.65 * glow)!)
    ctx.addPath(heart(centre: centre, radius: r))
    ctx.fillPath()

    // quality and what to do about it
    drawText("Signal quality", at: CGPoint(x: sideX, y: 292), size: 12, color: muted, in: ctx)
    if let latest = recording.quality.last(where: { $0.timeMs <= t })?.reading {
      drawText(String(format: "%.0f%%", latest.quality * 100), at: CGPoint(x: sideX, y: 326), size: 28,
               bold: true, color: latest.quality >= 0.5 ? good : pulse, in: ctx)
      drawText(advice(latest.suggestion), at: CGPoint(x: sideX, y: 350), size: 13, color: text, in: ctx)
    } else {
      drawText("––", at: CGPoint(x: sideX, y: 326), size: 28, bold: true, color: muted, in: ctx)
    }
    let beats = recording.beats.filter { $0.timeMs <= t }.count
    drawText("\(beats) beats so far", at: CGPoint(x: sideX, y: 420), size: 12, color: muted, in: ctx)
  }

  private func advice(_ suggestion: PlacementSuggestion) -> String {
    switch suggestion {
    case .none: return "Finger placement is good"
    case .coverWholeLens: return "Cover the whole lens"
    case .pressLighter: return "Press more lightly"
    case .pressHarder: return "Press a little harder"
    }
  }

  private func heart(centre c: CGPoint, radius r: CGFloat) -> CGPath {
    let path = CGMutablePath()
    path.move(to: CGPoint(x: c.x, y: c.y + r))
    path.addCurve(to: CGPoint(x: c.x - r, y: c.y - r * 0.3),
                  control1: CGPoint(x: c.x - r * 0.4, y: c.y + r * 0.6), control2: CGPoint(x: c.x - r, y: c.y + r * 0.2))
    path.addArc(center: CGPoint(x: c.x - r * 0.5, y: c.y - r * 0.3), radius: r * 0.5,
                startAngle: .pi, endAngle: 0, clockwise: false)
    path.addArc(center: CGPoint(x: c.x + r * 0.5, y: c.y - r * 0.3), radius: r * 0.5,
                startAngle: .pi, endAngle: 0, clockwise: false)
    path.addCurve(to: CGPoint(x: c.x, y: c.y + r),
                  control1: CGPoint(x: c.x + r, y: c.y + r * 0.2), control2: CGPoint(x: c.x + r * 0.4, y: c.y + r * 0.6))
    path.closeSubpath()
    return path
  }

  // MARK: summary

  private func drawSummary(alpha: Double, in ctx: CGContext) {
    ctx.saveGState()
    ctx.setAlpha(alpha)
    ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 0.65))
    ctx.fill(CGRect(origin: .zero, size: Self.canvas))

    let card = CGRect(x: 200, y: 70, width: 400, height: 310)
    ctx.setFillColor(panel)
    ctx.addPath(CGPath(roundedRect: card, cornerWidth: 14, cornerHeight: 14, transform: nil))
    ctx.fillPath()
    drawText("Session summary", at: CGPoint(x: card.minX + 28, y: card.minY + 44), size: 20, bold: true,
             color: text, in: ctx)

    guard let summary = recording.summary, let segment = summary.segments.first else {
      drawText("Not enough signal for a summary", at: CGPoint(x: card.minX + 28, y: card.minY + 90),
               size: 14, color: muted, in: ctx)
      ctx.restoreGState()
      return
    }
    let stats = segment.stats
    let rows: [(String, String, CGColor)] = [
      ("Heart rate", String(format: "%.0f bpm", stats.bpm), pulse),
      ("Heart-rate variability (RMSSD)", String(format: "%.0f ms", stats.rmssdMs), text),
      ("Mean beat-to-beat interval", String(format: "%.0f ms", stats.meanIntervalMs), text),
      ("Signal quality", String(format: "%.0f%%", stats.quality * 100), stats.quality >= 0.5 ? good : pulse),
      ("Intervals measured", "\(stats.intervalCount)", text),
      ("Length", String(format: "%.1f s", segment.durationMs / 1000), text),
    ]
    for (i, row) in rows.enumerated() {
      let y = card.minY + 92 + CGFloat(i) * 36
      drawText(row.0, at: CGPoint(x: card.minX + 28, y: y), size: 14, color: muted, in: ctx)
      drawText(row.1, at: CGPoint(x: card.maxX - 28, y: y), size: i == 0 ? 20 : 16, bold: true,
               color: row.2, align: .right, in: ctx)
    }
    if summary.segments.count > 1 {
      drawText("first of \(summary.segments.count) segments", at: CGPoint(x: card.midX, y: card.maxY - 12),
               size: 11, color: muted, align: .center, in: ctx)
    }
    ctx.restoreGState()
  }

  // MARK: text

  enum Alignment { case left, center, right }

  /// Draws `string` with its baseline starting (or centred, or ending) at `point`.
  private func drawText(_ string: String, at point: CGPoint, size: CGFloat, bold: Bool = false,
                        color: CGColor, align: Alignment = .left, in ctx: CGContext) {
    var font = CTFontCreateUIFontForLanguage(.system, size, nil)!
    if bold, let boldFont = CTFontCreateCopyWithSymbolicTraits(font, size, nil, .boldTrait, .boldTrait) {
      font = boldFont
    }
    let attributes: [CFString: Any] = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color]
    let line = CTLineCreateWithAttributedString(
      CFAttributedStringCreate(nil, string as CFString, attributes as CFDictionary))
    let width = CTLineGetTypographicBounds(line, nil, nil, nil)
    let x: CGFloat
    switch align {
    case .left: x = point.x
    case .center: x = point.x - width / 2
    case .right: x = point.x - width
    }
    ctx.saveGState()
    // the canvas is flipped to a top-left origin, so flip text back upright
    ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
    ctx.textPosition = CGPoint(x: x, y: point.y)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
  }
}
