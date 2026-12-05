// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine

public struct PeakDetectionStrategy {
  public let smoothing: PeakDetectionSmoothing
  public let detecting: PeakDetecting

  public init(smoothing: PeakDetectionSmoothing, detecting: PeakDetecting) {
    self.smoothing = smoothing
    self.detecting = detecting
  }
}
public enum PeakDetectionSmoothing {
  case none
  /// Not yet implemented: the Butterworth band-pass filter is being reimplemented. Using this option is a fatal error.
  case bandpass(samplingHz: Double, minimumHz: Double, maximumHz: Double, order: Int)
  case movingAverage(window: Int)
  case wavelet
}
public enum PeakDetecting {
  case significantChange(thresholdStdDev: Double, anomalyInfluence: Double)
  case difference(threshold: Double)
}

public protocol PeakAware {
  var isPeak : Bool { get }
  mutating func setPeak()
}

public typealias PeakAwarePoint = Point2D & PeakAware

public protocol HasPeaks {
  associatedtype Point : Point2D
  var peaks: [Point] { get }
}

public typealias PeakedSegment = SignalSegment & HasPeaks

public struct SegmentPeaks<Point:Point2D> : PeakedSegment {
  
  public let startMs: Double
  public let endMs: Double
  public let peaks: [Point]
  
  fileprivate init(startMs: Double, endMs: Double, _ peaks: [Point]) {
    self.startMs = startMs
    self.endMs = endMs
    self.peaks = peaks
  }
  
  public static func concat(_ items: [Self]) -> Self? {
    guard let start = items.first else { return nil }
    guard let end = items.last else { return nil }
    let elements = items.flatMap({ $0.peaks })
    return Self(startMs: start.startMs, endMs: end.endMs, elements)
  }
}

public func toPeaks<Point:PeakAwarePoint>(segment: SegmentPoints<Point>) -> SegmentPeaks<Point> {
  let peaks = segment.points.filter({ $0.isPeak })
  return SegmentPeaks(startMs: segment.startMs, endMs: segment.endMs, peaks)
}

public func getBestStrategy(samplingHz: Double) -> PeakDetectionStrategy {
  PeakDetectionStrategy(
    smoothing: .none,
    //smoothing: .bandpass(samplingHz: samplingHz, minimumHz: 0.1, maximumHz: 10, order: 1),
    //detecting: .significantChange(thresholdStdDev: 2, anomalyInfluence: 1)
    detecting: .difference(threshold: 0)
  )
}

extension SourcedPoint2D : PeakAware where Point : PeakAware {
  public var isPeak: Bool {
    get { source.isPeak }
  }
  
  public func setPeak() {
    _source.setPeak()
  }
}

extension Publisher {
  public func markPeaks(minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> PeakDetector<Output, Failure>
  where Output: PeakAwarePoint {
    return PeakDetector<Output, Failure>(self, minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
  }
  
  public func markPeaksAndTransform(minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> TransformingPeakDetector<Output, Failure>
  where Output: PeakAwarePoint {
    return TransformingPeakDetector<Output, Failure>(self, minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
  }
}

extension Array {
  public func markPeaks(minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> [Element]
  where Element : PeakAwarePoint {
    return handleError(tuple: self.publisher
      .markPeaks(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
      .collectBlocking(timeout: .now() + TimeInterval(10))
    )
  }
  public func filterPeaks(minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> [Element]
  where Element : PeakAwarePoint {
    return handleError(tuple: self.publisher
      .markPeaks(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
      .filter({ $0.isPeak })
      .collectBlocking(timeout: .now() + TimeInterval(5))
    )
  }
  
  public func markPeaksAndTransform(minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> [SourcedPoint2D<Element>]
  where Element : PeakAwarePoint {
    return handleError(tuple: self.publisher
      .markPeaksAndTransform(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
      .collectBlocking(timeout: .now() + TimeInterval(10))
    )
  }
  public func filterPeaksAndTransform(minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> [SourcedPoint2D<Element>]
  where Element : PeakAwarePoint {
    return handleError(tuple: self.publisher
      .markPeaksAndTransform(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
      .filter({ $0.isPeak })
      .collectBlocking(timeout: .now() + TimeInterval(10))
    )
  }
  
  fileprivate func handleError<Output, Failure>(tuple: ([Output]?, Subscribers.Completion<Failure>?)?) -> [Output] {
    guard let (maybeOutput, _) = tuple else {
      fatalError("peaks exceeded timeout")
    }
    guard let output = maybeOutput else {
      fatalError("Unexpected completion with no values returned.")
    }
    return output
  }
}


//fileprivate class PeakableSourcedPoint2D<Point : Point2D> : SourcedPoint2D<Point> {
//  var isPeakable : Bool
//
//  required init(source: Point) {
//    isPeakable = false
//    super.init(source: source)
//  }
//  required init(original: SourcedPoint2D<Point>, x:Double, y:Double) {
//    self.isPeakable = (original as? PeakableSourcedPoint2D<Point>)?.isPeakable ?? false
//    super.init(original: original, x: x, y: y)
//  }
//}

fileprivate func movingAverageScan<T: Point2D, P: Publisher>(_ subject: P, _ size: Int) -> AnyPublisher<P.Output, P.Failure>
where P.Output : SourcedPoint2D<T> {
  precondition(size == 1 || size % 2 != 0)
  if (size <= 1) {
    return subject.eraseToAnyPublisher()
  }
  return windowing(publisher: subject, size: size)
    .map({ window in
      let p = window[size/2]
      return p.map(
        y: window.reduce(0, { (sum : Double, p2: Point2D) -> Double in sum + p2.y }) / Double(size)
      )
    })
    .eraseToAnyPublisher()
}

fileprivate func differencePeakFinder<T: PeakAwarePoint, E>(
  _ subject: AnyPublisher<T, E>, lag: Int, threshold: Double
) -> AnyPublisher<T, E> {
  assert(threshold == 0)
  
  #if DEBUG
  NSLog("lag: \(lag); threshold: \(threshold)")
  var lastMax : T?, lastI : Int = -1, i = -1
  #endif
  return SlidingMax(window: lag*2).apply(subject, { $0.signal })
    .map { tuple in
      var ( max, element ) = tuple
      #if DEBUG
      i += 1
      if max {
        if let last = lastMax {
          let interval = element.ms - last.ms
          if i - lastI < lag || interval < minimumHeartBeatDurationMs {
            NSLog("\(interval)ms from \(lastI) to \(i) (\(i - lastI) frames)")
          }
        }
        
        lastMax = element
        lastI = i
      }
      #endif
      if max {
        element.setPeak()
      }
      return element
    }
    .eraseToAnyPublisher()
}

fileprivate func significantChangePeakFinder<P : Publisher, Point : PeakAwarePoint>(
  subject : P, minimumPeriod: Int, maximumPeriod: Int, thresholdStdDev: Double, influence: Double
) -> AnyPublisher<P.Output, P.Failure>
where P.Output : SourcedPoint2D<Point> {
  
  let detector = SignificantChangeDetector(lag: minimumPeriod / 2, thresholdStdDev: thresholdStdDev, influence: influence)
  
  #if DEBUG
  NSLog("minimumPeriod: \(minimumPeriod); maximumPeriod: \(maximumPeriod)")
  #endif
  
  let withSignal = subject.map({ p -> (Int, P.Output) in (detector.receive(p.y), p) })
  let windowed : AnyPublisher<[(Int, P.Output)], P.Failure> = windowing(publisher: withSignal, size: minimumPeriod)
  return windowed
    .map({ (window : [(Int, P.Output)]) in
      let hotseat = minimumPeriod/2
      var (signal, out) = window[hotseat]
      //NSLog("\(signal) \(out.y)")
      if (signal < 0) {
        let (_, max) = window.filter({ $0.0 < 0 }).max(by: { $0.1.y < $1.1.y })!
        if (max.y == out.y) {
          out.setPeak()
        }
      }
      return out
    })
    .eraseToAnyPublisher()
  //}
}

fileprivate func pipeline<P: Publisher>(_ subject: P, minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> AnyPublisher<SourcedPoint2D<P.Output>, P.Failure> where P.Output : PeakAware {
  let wrapped = subject.map({ SourcedPoint2D<P.Output>(source: $0) })
  
  let smoothed : AnyPublisher<SourcedPoint2D<P.Output>, P.Failure>
  switch strategy.smoothing {
  case .none:
    smoothed = wrapped.eraseToAnyPublisher()
  case .movingAverage(let window):
    smoothed = movingAverageScan(wrapped, window)
  case .bandpass:
    fatalError("PeakDetectionSmoothing.bandpass is not yet implemented: the Butterworth band-pass filter is being reimplemented.")
  case .wavelet:
    smoothed = waveletRebuild(wrapped)
  }
  
  let tagged : AnyPublisher<SourcedPoint2D<P.Output>, P.Failure>
  switch strategy.detecting {
  case .significantChange(let thresholdStdDev, let anomalyInfluence):
    tagged = significantChangePeakFinder(subject: smoothed,
                                         minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod,
                                         thresholdStdDev: thresholdStdDev, influence: anomalyInfluence)
  case .difference(let threshold):
    tagged = differencePeakFinder(smoothed, lag: minimumPeriod, threshold: threshold)
  }
  return tagged
}

public class PeakDetector<Input : PeakAwarePoint, Failure : Error> : Publisher {
  public typealias Output = Input
  fileprivate let publisher : AnyPublisher<Output, Failure>
  
  fileprivate init<P: Publisher>(_ upstream: P, minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) where P.Failure == Failure, P.Output == Input {
    let tagged = pipeline(upstream, minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
    let unwrapped = tagged.map({ $0.source })
    self.publisher = unwrapped.eraseToAnyPublisher()
  }
  
  public func receive<S>(subscriber: S)
    where S : Subscriber, Failure == S.Failure, Output == S.Input {
    publisher.subscribe(subscriber)
  }
}

public class TransformingPeakDetector<Input : PeakAwarePoint, Failure : Error> : Publisher {
  public typealias Output = SourcedPoint2D<Input>
  fileprivate let publisher : AnyPublisher<Output, Failure>
  
  fileprivate init<P: Publisher>(_ upstream: P, minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) where P.Failure == Failure, P.Output == Input {
    self.publisher = pipeline(upstream, minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
  }
  
  public func receive<S>(subscriber: S)
    where S : Subscriber, Failure == S.Failure, Output == S.Input {
    publisher.subscribe(subscriber)
  }
}
