// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation

public struct TimeMark {
  public var label : String
  public var ms : Double

  public init(label: String, ms: Double) {
    self.label = label
    self.ms = ms
  }

  public func toDict() -> NSDictionary {
    return [
      "label": label,
      "ms": ms
    ] as NSDictionary
  }
}

public struct MarkedSegment<Point: Point2D>: PeakedSegment {
  public var startMs: Double
  public var endMs: Double
  
  public var start : TimeMark?
  public var end : TimeMark?
  public var peaks : [Point]
  
  public init(startMs: Double, endMs: Double, start: TimeMark?, end: TimeMark?, peaks: [Point]) {
    self.startMs = startMs
    self.endMs = endMs
    self.start = start
    self.end = end
    self.peaks = peaks
  }
  
  public static func concat(_ items: [Self]) -> Self? {
    guard let start = items.first else { return nil }
    guard let end = items.last else { return nil }
    let elements = items.flatMap({ $0.peaks })
    return Self(startMs: start.startMs, endMs: end.endMs, start: start.start, end: end.end, peaks:elements)
  }
}


public func segmentByTimeMarks<Point: Point2D, Peak: Point2D>(points: [Point], peaks: [Peak], marks: [TimeMark]) -> [MarkedSegment<Peak>] {
  guard let startPoint = points.first else {
    return []
  }
  guard let endPoint = points.last else {
    return []
  }
  let startMs = startPoint.x
  let endMs = endPoint.x
  if (peaks.isEmpty || marks.isEmpty) {
    return [MarkedSegment(startMs: startMs, endMs: endMs, start: nil, end: nil, peaks: peaks)]
  }
  let m = marks.sorted(by: { $0.ms < $1.ms })
  var markI : Int = 0
  var pendingData = [Peak]()
  var segments = [MarkedSegment<Peak>]()
  for d in peaks {
    while markI < m.count && m[markI].ms < d.x {
      let thisMark = m[markI]
      if markI == 0 {
        segments.append(MarkedSegment(startMs: startMs, endMs: thisMark.ms, start: nil, end: thisMark, peaks: pendingData))
      } else {
        let prevMark = m[markI-1]
        segments.append(MarkedSegment(startMs: prevMark.ms, endMs: thisMark.ms, start: prevMark, end: thisMark, peaks: pendingData))
      }
      pendingData = [Peak]()
      markI += 1
    }
    pendingData.append(d)
  }
  if (pendingData.count > 0) {
    NSLog("last data \(String(describing: pendingData.last))")
    let thisMark = markI < m.count ? m[markI] : nil
    if markI == 0 {
      segments.append(MarkedSegment(startMs: startMs, endMs: endMs, start: nil, end: thisMark, peaks: pendingData))
    } else {
      let prevMark = m[markI-1]
      segments.append(MarkedSegment(startMs: prevMark.ms, endMs: endMs, start: prevMark, end: thisMark, peaks: pendingData))
    }
  }
  return segments
}
