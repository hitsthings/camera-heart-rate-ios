// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine


public protocol Interpolator {
  associatedtype Input
  associatedtype Output
  func send(_ x: Input, _ y: Output)
  func interpolate(_ queryX: Input) -> Output
}

public protocol InterpolationAware {
  var isInterpolated : Bool { get }
}

extension DerivedSample : InterpolationAware where Source : InterpolationAware {
  public var isInterpolated: Bool { get { source.isInterpolated } }
}

public class SampleInterpolator<Element : SignalSample, I : Interpolator> where I.Input == Double, I.Output == Double {
  public let interpolator : I
  public let create : (I.Input, I.Output) -> Element
  
  public init(interpolator: I, create: @escaping (I.Input, I.Output) -> Element) {
    self.interpolator = interpolator
    self.create = create
  }
  
  public func send(_ element: Element) {
    interpolator.send(element.timeMs, element.value)
  }
  public func interpolate(_ queryX: I.Input) -> Element {
    let y = interpolator.interpolate(queryX)
    return create(queryX, y)
  }
}

public class CubicSplineInterpolator {
  public typealias Input = Double
  public typealias Output = Double
  public typealias Failure = Never
  
  public enum BoundaryStrategy {
    case natural
    case parabolicRunout
    case cubicRunout
  }
  
  //var lock = Lock()
  
  public let boundary: BoundaryStrategy
  
  // 2048 is a bit more than 60s at 30fps
  private static let INITIAL_CAPACITY = 2048
  
  private static let ZEROES = [Double](repeating: 0, count: INITIAL_CAPACITY)
  
  // the incoming point data, x's and y's
  private var xs = [Double](repeating: 0, count: INITIAL_CAPACITY)
  private var ys = [Double](repeating: 0, count: INITIAL_CAPACITY)
  
  // delta from last point
  private var xDiff = [Double](repeating: 0, count: INITIAL_CAPACITY)
  private var yDiff = [Double](repeating: 0, count: INITIAL_CAPACITY)
  // slope from last point
  private var slope = [Double](repeating: 0, count: INITIAL_CAPACITY)
  
  // NFI
  private var yy = [Double](repeating: 0, count: INITIAL_CAPACITY)
  private var l = [Double](repeating: 0, count: INITIAL_CAPACITY)
  private var u = [Double](repeating: 0, count: INITIAL_CAPACITY)
  private var z = [Double](repeating: 0, count: INITIAL_CAPACITY)
  
  // coefficients in the equation y = a*x^3 + b*x^2 + c*x + d
  // each interval between real points uses its own coefficients, and an origin of (previous real X value, 0)
  private var a = [Double](repeating: 0, count: INITIAL_CAPACITY)
  private var b = [Double](repeating: 0, count: INITIAL_CAPACITY)
  private var c = [Double](repeating: 0, count: INITIAL_CAPACITY)
  //private var d = [Double](repeating: 0, count: INITIAL_CAPACITY) same as ys
  
  private var lastIndex : Int = -1
  private var nextBackfillIndex : Int = -1
  
  public init(boundary: BoundaryStrategy) {
    self.boundary = boundary
  }
  
  private func forwardPropagate(_ x: Input, _ y: Output) {
    // The spline needs strictly increasing x. Ignore repeated or out-of-order points (and
    // non-finite values) rather than letting a zero or negative step turn every coefficient NaN.
    guard x.isFinite && y.isFinite else { return }
    if lastIndex >= 0 && x <= xs[lastIndex] { return }
    lastIndex += 1
    nextBackfillIndex = lastIndex
    ensureCapacity()
    
    let i = lastIndex
    xs[i] = x
    ys[i] = y
    
    _forwardPropagateOneTrailing()
  }
  
  // populate the values that require a point registered in front of them
  // some also require an extra point behind them
  private func _forwardPropagateOneTrailing() {
    if (lastIndex < 1) { return }
    
    let i = lastIndex - 1
    
    let xd = xs[lastIndex] - xs[i]
    let yd = ys[lastIndex] - ys[i]
    assert(xd > 0)
    xDiff[i] = xd
    yDiff[i] = yd
    slope[i] = yd/xd
    
    
    if (i == 0) {
      yy[i] = 0
      applyBorderOption(i: i)
      return
    }
    
    yy[i] = 3 * (slope[i] - slope[i - 1])
    
    l[i] = 2 * xDiff[i] + (2 - u[i-1]) * xDiff[i-1]
    assert(l[i] != 0)
    u[i] = xDiff[i] / l[i]
    z[i] = (yy[i] - xDiff[i-1] * z[i-1]) / l[i]
  }
  
  private func backwardPropagate(_ to: Int) {
    guard (nextBackfillIndex >= to) else { return }
    
    //lock.lock()
    //defer { lock.unlock() }
    //guard (nextBackfillIndex >= to) else { return }
    
    let isLong = nextBackfillIndex > to + 50
    if (isLong) {
      NSLog("Starting long back propagation: \(nextBackfillIndex - to)")
    }
    
    
    var i = nextBackfillIndex
    while i >= to {
      if i == lastIndex {
        a[i] = 0
        b[i] = 0
        c[i] = 0
        applyBorderOption(i: i)
      } else {
        assert(xDiff[i] > 0)
        b[i] = z[i] - u[i] * b[i + 1]
        c[i] = yDiff[i] / xDiff[i] - xDiff[i] * (b[i + 1] + 2.0 * b[i]) / 3.0
        a[i] = (b[i + 1] - b[i]) / (3 * xDiff[i])
      }
      // d[i] = ys[i]
      i -= 1
    }
    nextBackfillIndex = to - 1
    
    if (isLong) {
      NSLog("Done long back propagation")
    }
  }
  
  // find the xs index just before queryX
  private func customBinarySearch(_ queryX: Double) -> Int {
      var low = 0
      var high = lastIndex + 1
      while low != high {
        let mid = xs.index(low, offsetBy: xs.distance(from: low, to: high)/2)
          if xs[mid] <= queryX {
            low = xs.index(after: mid)
          } else {
            high = mid
          }
      }
      return max(0, low - 1)
  }
  
  public func _interpolate(_ queryX: Double) -> Double {
    if lastIndex < 0 { return 0 } // if no inputs, default to 0
    
    let i = customBinarySearch(queryX)
    
    backwardPropagate(i)
    
    let dX: Double = queryX - xs[i]
    return (
      a[i] * pow(dX, 3) +
      b[i] * pow(dX, 2) +
      c[i] *     dX +
      ys[i]
    )
  }
  
  private func applyBorderOption(i : Int) {
    switch boundary {
    case .natural:
      l[i] = 1
      u[i] = 0
      z[i] = 0
    default:
      fatalError("TODO - other border options for cubic interpolation")
    }
  }
  
  private func ensureCapacity() {
    if (lastIndex >= xs.count - 1) {
      xs.append(contentsOf: CubicSplineInterpolator.ZEROES)
      ys.append(contentsOf: CubicSplineInterpolator.ZEROES)
      xDiff.append(contentsOf: CubicSplineInterpolator.ZEROES)
      yDiff.append(contentsOf: CubicSplineInterpolator.ZEROES)
      slope.append(contentsOf: CubicSplineInterpolator.ZEROES)
      yy.append(contentsOf: CubicSplineInterpolator.ZEROES)
      l.append(contentsOf: CubicSplineInterpolator.ZEROES)
      u.append(contentsOf: CubicSplineInterpolator.ZEROES)
      z.append(contentsOf: CubicSplineInterpolator.ZEROES)
      a.append(contentsOf: CubicSplineInterpolator.ZEROES)
      b.append(contentsOf: CubicSplineInterpolator.ZEROES)
      c.append(contentsOf: CubicSplineInterpolator.ZEROES)
    }
  }
}

extension CubicSplineInterpolator : Interpolator {
  public func send(_ x: Input, _ y: Output) {
    forwardPropagate(x, y)
  }
  public func interpolate(_ queryX: Input) -> Output {
    return _interpolate(queryX)
  }
}

extension Publisher {
  
  /// Returns real and interpolated points together: each real point followed by `addedPoints`
  /// interpolated ones. The last two real points are dropped (they have no look-ahead), so the
  /// stream ends on a real point. Every point is also sent to `interpolator`; points it has
  /// already seen are ignored, so one interpolator can be shared across subscriptions.
  public func interpolating<Element : SignalSample, I:Interpolator, E>(adding addedPoints: Int, interpolator: SampleInterpolator<Element, I>) -> AnyPublisher<Element, E>
  where Failure == E, Output == Element, I.Input == Double, I.Output == Double {
    //let windowed : AnyPublisher<(In?, In?, In?, In?), E> = windowing4(self)
    return windowing4(self)
      .flatMap({ ps -> AnyPublisher<Element, E> in
        if let latest = ps.3 {
          interpolator.send(latest)
          if (ps.0 != nil) {
            let diff = ps.1!.timeMs - ps.0!.timeMs
            let interval = diff/Double(addedPoints + 1)
            let interpolatedPoints : [Element] = (0..<Swift.max(0, addedPoints)).map({ i in ps.0!.timeMs + Double(i + 1)*interval })
              .map(interpolator.interpolate(_:))
            return (
              [ ps.0! ] + interpolatedPoints
            )
            .publisher
            .setFailureType(to: E.self)
            .eraseToAnyPublisher()
          }
        } else if ps.2 != nil, let first = ps.0 { // if we've reached the end (and only just did so - we still have 3 unpublished points)
          // then publish the point right after the last interpolated value, so we end on a real point.
          return Just(first)
            .setFailureType(to: E.self)
            .eraseToAnyPublisher()
        }
        return Empty(completeImmediately: true).eraseToAnyPublisher()
      })
      .eraseToAnyPublisher()
  }
}

extension Array {
  
  public func interpolate<I: Interpolator>(adding: Int, interpolator: SampleInterpolator<Element, I>) -> Self
  where Element : SignalSample {
    self.forEach({ interpolator.send($0) })
    return self.interpolate(adding: adding, prepopulatedInterpolator: interpolator)
  }
  
  // TODO - use for blah in 0...points.count so we can iterate throuvgh all points just once for faster perf
  // now that we have the full signal, generated interpolated points all along it
  public func interpolate<I: Interpolator>(adding addedPoints: Int, prepopulatedInterpolator interpolator: SampleInterpolator<Element, I>) -> Self
  where Element : SignalSample {
    if (self.isEmpty) {
      return [Element]()
    }
    
    var out = [Element]()
    let multiplier = addedPoints + 1
    out.reserveCapacity((self.count - 1) * multiplier + 1)
    for i in 0..<(self.count-1) {
      let p1 = self[i]
      let p2 = self[i+1]
      let xDiff = p2.timeMs - p1.timeMs
      out.append(p1)
      let interval = xDiff / Double(multiplier)
      for i in 1..<multiplier {
        let queryX = p1.timeMs + interval * Double(i)
        let interpolated = interpolator.interpolate(queryX)
        out.append(interpolated)
      }
    }
    out.append(self.last!)
    return out
  }
}

