// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed


import Foundation

public protocol Point2D {
  var x : Double { get }
  var y : Double { get }
}
extension Point2D {
  public var ms: Double { get { x } }
  public var signal: Double { get { y } }
}

extension Sequence where Element : Point2D {
  public func toVariables() -> (xs: [Double], ys: [Double]) {
    var xs = [Double]()
    var ys = [Double]()
    for p in self {
      xs.append(p.x)
      ys.append(p.y)
    }
    return (xs: xs, ys: ys)
  }
}
extension Collection where Element : Point2D {
  public func toVariables() -> (xs: [Double], ys: [Double]) {
    var xs = [Double]()
    var ys = [Double]()
    xs.reserveCapacity(self.count)
    ys.reserveCapacity(self.count)
    for p in self {
      xs.append(p.x)
      ys.append(p.y)
    }
    return (xs: xs, ys: ys)
  }
}

public class SourcedPoint2D<Point : Point2D> : Point2D {
  
  public let x: Double
  public let y: Double
  internal var _source: Point
  public var source: Point { get { _source } }
  
  public required init(source: Point) {
    self._source = source
    self.x = source.x
    self.y = source.y
  }
  
  public required init(original: SourcedPoint2D<Point>, x: Double, y: Double) {
    self._source = original.source
    self.x = x
    self.y = y
  }
  
  public func map(x: Double? = nil, y: Double? = nil) -> Self {
    return Self(original: self, x:x ?? self.x, y:y ?? self.y)
  }
}
