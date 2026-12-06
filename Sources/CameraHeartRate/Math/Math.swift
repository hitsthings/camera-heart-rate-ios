// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine

internal func successiveDifferences<T : FloatingPoint & Numeric>(_ xs: [T?]) -> [T] {
  return zip(xs, xs.suffix(from: 1)).compactMap { (ab: (T?, T?)) -> T? in
    let (a, b) = ab
    return a != nil && b != nil ? b! - a! : nil
  }
}

internal func rootMeanSquared<T : FloatingPoint & Numeric>(_ xs: [T]) -> T {
  if xs.isEmpty {
    return 0
  }
  let sumOfSquares = xs.map({
    return $0 * $0
  }).reduce(T(0), { $0 + $1 })
  if sumOfSquares == 0 {
    return 0
  }
  return sqrt(sumOfSquares / T(xs.count))
}

func mean<S: Sequence>(_ xs: S) -> Double where S.Element == Double {
  var count : Int = 0
  return xs.reduce(0, { (a,b) in
    count += 1
    return a + b
  }) / Double(count)
}
func mean(_ xs: [Double]) -> Double {
  xs.reduce(0, { (a,b) in a + b }) / Double(xs.count)
}

func stdDev<S: Sequence>(_ xs: S, mean: Double) -> Double where S.Element == Double {
  var count : Int = 0
  let sumSquaredDiffs = xs
    .map { x in
      count += 1
      return (x - mean) * (x - mean)
    }
    .reduce(0.0, { (a,b) in a + b })
  return count == 0 ? 0 : sqrt(sumSquaredDiffs / Double(count))
}
func stdDev(_ xs: [Double], mean: Double) -> Double {
  if xs.isEmpty {
    return 0
  }
  let sumSquaredDiffs = xs
    .map { x in (x - mean) * (x - mean) }
    .reduce(0, { (a,b) in a + b })
  return sqrt(sumSquaredDiffs / Double(xs.count))
}

func linearRegression(xs: [Double], ys: [Double]) -> LinearRegression {
  let xxs = xs.map { x in x * x }
  let yys = ys.map { y in y * y }
  let xys = zip(xs, ys).map { (a, b) in a * b }
  let mX : Double = mean(xs)
  let mY : Double = mean(ys)
  let mXY : Double = mean(xys)
  let mXX : Double = mean(xxs)
  let mYY : Double = mean(yys)
  let rXY = (mXY - (mX * mY)) / sqrt((mXX - mX * mX) * (mYY - mY * mY))
  let m = rXY * stdDev(ys, mean: mY) / stdDev(xs, mean: mX)
  let b = mY - (m * mX)
  return LinearRegression(m:m, b:b)
}


// incremental work inspired by
// https://nestedsoftware.com/2018/03/27/calculating-standard-deviation-on-streaming-data-253l.23919.html
class SlidingStats {
  let size:Int
  
  private var window : [Double] = []
  private var windowSum = 0.0
  private var windowMean = 0.0
  private var windowDSquared = 0.0
  private var removalsSinceRecompute = 0
    
  init(size: Int) {
    precondition(size > 0)
    self.size = size
  }
    
  var last: Double? { get { window.last } }
  var isFilled: Bool { get { window.count == size } }
    
  func stdDev() -> Double {
    return window.count > 0 ? sqrt(max(0, windowDSquared) / Double(window.count)) : 0
  }
  func mean() -> Double {
    return windowMean
  }
    
  func receive(_ y : Double) {
    // add new
    window.append(y)
    
    windowSum += y
    let previousMean = windowMean
    windowMean = windowSum / Double(window.count)
    let dSquaredIncrement = (y - windowMean) * (y - previousMean)
    windowDSquared += dSquaredIncrement
    
    // remove old
    if window.count > size {
      let oldY = window.removeFirst()
      windowSum -= oldY
      let previousMean = windowMean
      windowMean = windowSum / Double(window.count)
      let dSquaredDecrement = (oldY - windowMean) * (oldY - previousMean)
      windowDSquared -= dSquaredDecrement

      // The running updates accumulate rounding error; recompute exactly once per window length.
      removalsSinceRecompute += 1
      if removalsSinceRecompute >= size {
        removalsSinceRecompute = 0
        windowSum = window.reduce(0, +)
        windowMean = windowSum / Double(window.count)
        windowDSquared = window.reduce(0) { $0 + ($1 - windowMean) * ($1 - windowMean) }
      }
    }
  }
}

class SlidingMean {
  let size:Int
  
  private var window : [Double] = []
  private var windowSum = 0.0
    
  init(size: Int) {
    precondition(size > 0)
    self.size = size
  }
    
  var last: Double? { get { window.last } }
  var isFilled: Bool { get { window.count == size } }
  func mean() -> Double {
    return windowSum / Double(window.count)
  }
    
  func receive(_ y : Double) {
    // add new
    window.append(y)
    
    windowSum += y

    // remove old
    if window.count > size {
      windowSum -= window.removeFirst()
    }
  }
}

protocol Regression {
  func get(_ queryX: Double) -> Double
  func error(x:Double, y:Double) -> Double
}

struct LinearRegression {
  let m: Double
  let b: Double
}
extension LinearRegression : Regression {
  func get(_ queryX: Double) -> Double {
    return m * queryX + b
  }
  func error(x:Double, y:Double) -> Double {
    return y - get(x)
  }
}

class SlidingLinearRegressor {
  let sX : SlidingStats
  let sY : SlidingStats
  let sXX : SlidingMean
  let sYY : SlidingMean
  let sXY : SlidingMean
  
  init(size: Int) {
    self.sX = SlidingStats(size: size)
    self.sY = SlidingStats(size: size)
    self.sXX = SlidingMean(size: size)
    self.sYY = SlidingMean(size: size)
    self.sXY = SlidingMean(size: size)
  }
  
  func receive(x: Double, y: Double) {
    sX.receive(x)
    sY.receive(y)
    sXX.receive(x * x)
    sYY.receive(y * y)
    sXY.receive(x * y)
  }
  
  func regress() -> LinearRegression {
    let mX : Double = sX.mean()
    let mY : Double = sY.mean()
    let mXY : Double = sXY.mean()
    let mXX : Double = sXX.mean()
    let mYY : Double = sYY.mean()
    let rXY = (mXY - (mX * mY)) / sqrt((mXX - mX * mX) * (mYY - mY * mY))
    let m = rXY * sY.stdDev() / sX.stdDev()
    let b = mY - (m * mX)
    return LinearRegression(m:m, b:b)
  }
}

class SlidingMax<Element> {
  typealias Value = Double
  
  var nextIndex = 0
  var maxes : [(distance:Int, value:Value, index:Int, element: Element)] = []
  var toProcess : [(element:Element, index:Int)] = []
  let requiredDistance : Int
  let windowLength: Int
  
  init(window: Int) {
    self.windowLength = window
    self.requiredDistance = window / 2
  }
  
  private func maxDistancePast(_ value: Value) -> Int {
    var distance = 0
    for i in stride(from: maxes.count - 1, through: 0, by: -1) {
      let prev = maxes[i]
      // An equal value never displaces an earlier one, so a flat (e.g. clipped) stretch
      // yields at most one maximum: its first sample.
      let existingWins = value <= prev.value
      if existingWins { // new value isn't as big as this one. we stop here
        if i < maxes.count - 1 { // remove all the elements we counted as beat.
          maxes.removeLast(maxes.count - i - 1)
        }
        return distance
      }
      // increase our distance by 1 for the element we beat, and any elements that element beat (that element's distance).
      distance += prev.distance + 1
    }
    // we beat em all, remove them all
    maxes.removeAll()
    return distance
  }
  
  func process(_ element: Element, value: Value) -> (max: Bool, element: Element)? {
    // add the new element
    toProcess.append((element:element, index: nextIndex))
    maxes.append((distance: maxDistancePast(value), value: value, index: nextIndex, element: element))
    nextIndex += 1
    
    // if we have added enough elements that we might actually have a local max...
    if toProcess.count > requiredDistance {
      // remove the oldest one
      let processing = toProcess.removeFirst()
      // if the oldest unprocessed element is NOT the oldest local maxima,
      // then it must have been removed by an element that came after. So it's not a max in both directions
      if maxes[0].index != processing.index {
        return (max: false, element: processing.element)
      }
      // otherwise, we know that it hasn't been removed yet and is therefore the max toward the future
      let entry = maxes.removeFirst()
      // if it's also the max toward the past, then it's good
      return (max: entry.distance >= requiredDistance, element: processing.element)
    }
    return nil
  }
  
  private func flush() -> [(max: Bool, element: Element)] {
    let ret = toProcess.map { (max: false, element: $0.element) }
    toProcess.removeAll()
    return ret
  }
  
  /// Labels each element of `subject` as a local maximum or not. Each subscription gets its own
  /// detection state; this instance's own state is not used.
  func apply<P : Publisher>(_ subject: P, _ getValue: @escaping (P.Output) -> Value) -> AnyPublisher<(max: Bool, element:P.Output), P.Failure> where P.Output == Element {
    let window = windowLength
    return Deferred { () -> AppendingPublisher<Publishers.CompactMap<P, (max: Bool, element: Element)>> in
      let state = SlidingMax(window: window)
      return AppendingPublisher(
        subject.compactMap { state.process($0, value: getValue($0)) },
        conclude: { state.flush() }
      )
    }
    .eraseToAnyPublisher()
  }
}

class AppendingPublisher<Upstream: Publisher> : Publisher {
  typealias Output = Upstream.Output
  typealias Failure = Upstream.Failure
  
  let upstream : Upstream
  let conclude : () -> [Output]
  init(_ upstream: Upstream, conclude: @escaping () -> [Output]) {
    self.upstream = upstream
    self.conclude = conclude
  }
  
  /// After `upstream` finishes, emits the elements `conclude` returns, honouring downstream demand.
  /// `conclude` is not called if `upstream` fails or the subscription is cancelled.
  func receive<S>(subscriber: S) where S : Subscriber, Failure == S.Failure, Output == S.Input {
    let conclude = self.conclude
    upstream
      .append(Deferred { Publishers.Sequence<[Output], Failure>(sequence: conclude()) })
      .receive(subscriber: subscriber)
  }
}

class RunningApproximatePercentiles {
  
  struct Stats {
    let median: Double
    let p10: Double
    let p90: Double
  }
  
  let minValue : Int
  let maxValue : Int
  let errorMargin : Int
  let maxI : Int
  
  fileprivate var countBuckets : [Int]
  fileprivate var stats : Stats? = nil
  
  init(min: Int, max: Int, errorMargin: Int) {
    self.minValue = min
    self.maxValue = max
    self.errorMargin = errorMargin
    self.maxI = (max - min) / errorMargin
    self.countBuckets = [Int](repeating: 0, count: maxI + 1)
  }
  
  func send(_ x : Double) {
    if _send(x) {
      stats = nil
    }
  }
  
  func send(_ xs : [Double]) {
    for x in xs {
      _send(x)
    }
    stats = nil
  }
  
  func getStats() -> Stats? {
    if stats != nil {
      return stats
    }
    stats = calculateStats()
    return stats
  }
  
  @discardableResult
  fileprivate func _send(_ _x : Double) -> Bool {
    guard _x.isFinite else { return false }
    let x = Int(_x)
    if x < minValue || x > maxValue {
      return false
    }
    let i = (x - minValue) / errorMargin
    countBuckets[i] += 1
    return true
  }
  
  fileprivate func calculateStats() -> Stats? {
    let count = countBuckets.reduce(0, { $0 + $1 })
    if count == 0 {
      return nil
    }

    // 0-based rank of the sample each percentile sits on
    let p10N = count*1/10
    let medianN = count/2
    let p90N = count*9/10

    var numBelow = 0 // samples in buckets before bucket i
    var i = 0
    let min = Double(minValue)
    let err = Double(errorMargin)

    let vals = [p10N, medianN, p90N].map { (rank: Int) -> Double in
      // advance to the bucket that holds the sample of this rank
      while i < self.maxI && numBelow + self.countBuckets[i] <= rank {
        numBelow += self.countBuckets[i]
        i += 1
      }
      return (Double(i) + 0.5) * err + min // 0.5 to get the middle of the bucket range
    }
    let stats = Stats(median: vals[1], p10: vals[0], p90: vals[2])
    #if DEBUG
    let printBuckets = countBuckets
      .enumerated()
      .compactMap {
        if $0.element <= 0 {
          return nil
        }
        let min = $0.offset * errorMargin + minValue
        return "[\(min), \(min + errorMargin)): \($0.element)"
      }
      .joined(separator: ", ")
    NSLog("countBuckets: \(printBuckets)")
    NSLog("median: \(stats.median), p10: \(stats.p10), p90: \(stats.p90)")
    #endif
    return stats
  }
}

// This uses https://stackoverflow.com/questions/22583391/peak-signal-detection-in-realtime-timeseries-data?noredirect=1&lq=1
// TODO: Should credit if we stick with this
class SignificantChangeDetector {
  let window : SlidingStats
  let thresholdStdDev : Double
  let influence : Double
  init(lag: Int, thresholdStdDev: Double, influence: Double) {
    self.window = SlidingStats(size: lag)
    self.thresholdStdDev = thresholdStdDev
    self.influence = influence
  }

  func receive(_ y : Double) -> Int {
    if !window.isFilled || abs(y - window.mean()) <= thresholdStdDev * window.stdDev() {
      window.receive(y)
      return 0
    }
    // significant
    let signal = y > window.mean() ? 1 : -1
    let lastY = window.last!
    window.receive(influence * y + (1 - influence) * lastY)
    return signal
  }
}
