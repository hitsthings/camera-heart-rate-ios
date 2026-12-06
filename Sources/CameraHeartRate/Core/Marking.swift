// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation

/// A labelled moment in a session, such as the start of an exercise. The summary is split at marks.
public struct TimeMark: Codable, Equatable {
  public var label : String
  /// Milliseconds since the session's first frame.
  public var timeMs : Double

  public init(label: String, timeMs: Double) {
    self.label = label
    self.timeMs = timeMs
  }

  // JSON keeps the summary's original key for the time
  private enum CodingKeys: String, CodingKey {
    case label
    case timeMs = "ms"
  }
}

public struct MarkedSegment<Sample: SignalSample>: PeakedSegment {
  public var startMs: Double
  public var endMs: Double
  
  public var start : TimeMark?
  public var end : TimeMark?
  public var peaks : [Sample]
  
  public init(startMs: Double, endMs: Double, start: TimeMark?, end: TimeMark?, peaks: [Sample]) {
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


/// Splits the recording at each `TimeMark`: one segment from the first point to the first mark, one
/// between each pair of consecutive marks, and one from the last mark to the last point, whether or
/// not any peaks fall inside. A peak exactly on a mark belongs to the segment ending there.
public func segmentByTimeMarks<Sample: SignalSample, Peak: SignalSample>(points: [Sample], peaks: [Peak], marks: [TimeMark]) -> [MarkedSegment<Peak>] {
  guard let startPoint = points.first, let endPoint = points.last else {
    return []
  }
  let startMs = startPoint.timeMs
  let endMs = endPoint.timeMs
  let m = marks.sorted(by: { $0.timeMs < $1.timeMs })

  var segments = [MarkedSegment<Peak>]()
  var remaining = peaks[...]
  for i in 0...m.count {
    let start = i > 0 ? m[i - 1] : nil
    let end = i < m.count ? m[i] : nil
    let segmentEnd = end?.timeMs ?? endMs
    var segmentPeaks = [Peak]()
    // the last segment takes every remaining peak
    while let peak = remaining.first, end == nil || peak.timeMs <= segmentEnd {
      segmentPeaks.append(peak)
      remaining = remaining.dropFirst()
    }
    segments.append(MarkedSegment(startMs: start?.timeMs ?? startMs, endMs: segmentEnd, start: start, end: end, peaks: segmentPeaks))
  }
  return segments
}
