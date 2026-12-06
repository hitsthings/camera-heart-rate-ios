// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed



public protocol SignalSegment {
  var startMs: Double { get }
  var endMs: Double { get }
  
  static func concat(_ items : [Self]) -> Self?
}

extension SignalSegment {
  public var durationMs : Double { get { endMs - startMs } }
}

extension Array where Element : SignalSegment {
  public func join() -> Element? {
    return Element.concat(self)
  }
}

public struct SegmentPoints<Sample:SignalSample> : SignalSegment {
  
  public let startMs: Double
  public let endMs: Double
  public let points : [Sample]
  
  public init(startMs: Double, endMs: Double, _ points: [Sample]) {
    self.startMs = startMs
    self.endMs = endMs
    self.points = points
  }
  
  public static func concat(_ items : [Self]) -> Self? {
    guard let start = items.first else { return nil }
    guard let end = items.last else { return nil }
    let elements = items.flatMap({ $0.points })
    return Self(startMs: start.startMs, endMs: end.endMs, elements)
  }
}

public func toSegment<Sample:SignalSample>(points: [Sample]) -> SegmentPoints<Sample>? {
  if points.isEmpty {
    return nil
  }
  return SegmentPoints(startMs: points.first!.timeMs, endMs: points.last!.timeMs, points)
}
