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
  /// `ButterworthBandPass` with `sections` biquads (order `2 * sections`) on each edge, after removing
  /// the leading DC offset. `lowHz` and `highHz` are the −3 dB cutoffs. An edge with nothing to filter
  /// is skipped: `lowHz <= 0` leaves only the low-pass, `highHz >= samplingHz / 2` only the high-pass.
  case bandpass(samplingHz: Double, lowHz: Double, highHz: Double, sections: Int)
  /// Centred moving average over `window` points (clipped at the ends of the stream).
  case movingAverage(window: Int)
  /// Stationary-wavelet (Symlet-4) band limiting to the level-3 details.
  case wavelet
}
public enum PeakDetecting {
  /// Robust z-score detection: marks the last high point before each fall of more than
  /// `thresholdStdDev` standard deviations below the recent mean. Suits raw camera brightness, where
  /// each beat starts with a sharp fall; it finds nothing on a signal whose beats only fall slowly.
  case significantChange(thresholdStdDev: Double, anomalyInfluence: Double)
  /// Marks local maxima at least `minimumPeriod` points from any larger value. With `threshold > 0`,
  /// a maximum must also rise more than `threshold` above the lowest point within that distance.
  case difference(threshold: Double)
}

public protocol PeakAware {
  var isPeak : Bool { get }
  mutating func setPeak()
}

public typealias PeakAwareSample = SignalSample & PeakAware

protocol HasPeaks {
  associatedtype Sample : SignalSample
  var peaks: [Sample] { get }
}

typealias PeakedSegment = SignalSegment & HasPeaks

struct SegmentPeaks<Sample:SignalSample> : PeakedSegment {
  
  let startMs: Double
  let endMs: Double
  let peaks: [Sample]
  
  fileprivate init(startMs: Double, endMs: Double, _ peaks: [Sample]) {
    self.startMs = startMs
    self.endMs = endMs
    self.peaks = peaks
  }
  
  static func concat(_ items: [Self]) -> Self? {
    guard let start = items.first else { return nil }
    guard let end = items.last else { return nil }
    let elements = items.flatMap({ $0.peaks })
    return Self(startMs: start.startMs, endMs: end.endMs, elements)
  }
}

func toPeaks<Sample:PeakAwareSample>(segment: SegmentPoints<Sample>) -> SegmentPeaks<Sample> {
  let peaks = segment.points.filter({ $0.isPeak })
  return SegmentPeaks(startMs: segment.startMs, endMs: segment.endMs, peaks)
}

extension PeakDetectionStrategy {
  /// The strategy the session uses for a signal sampled at `samplingHz`.
  public static func best(samplingHz: Double) -> PeakDetectionStrategy {
    PeakDetectionStrategy(
      smoothing: .none,
      //smoothing: .bandpass(samplingHz: samplingHz, lowHz: 0.1, highHz: 10, sections: 1),
      //detecting: .significantChange(thresholdStdDev: 2, anomalyInfluence: 1)
      detecting: .difference(threshold: 0)
    )
  }
}

extension DerivedSample : PeakAware where Source : PeakAware {
  public var isPeak: Bool {
    get { source.isPeak }
  }
  
  public func setPeak() {
    _source.setPeak()
  }
}

extension Publisher {
  public func markPeaks(minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> PeakDetector<Output, Failure>
  where Output: PeakAwareSample {
    return PeakDetector<Output, Failure>(self, minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
  }
  
  public func markPeaksAndTransform(minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> TransformingPeakDetector<Output, Failure>
  where Output: PeakAwareSample {
    return TransformingPeakDetector<Output, Failure>(self, minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
  }
}

extension Array {
  // The detection pipeline is synchronous, so over an array it completes inside `sink`.
  public func markPeaks(minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> [Element]
  where Element : PeakAwareSample {
    return collectSynchronously(self.publisher
      .markPeaks(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy))
  }
  public func filterPeaks(minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> [Element]
  where Element : PeakAwareSample {
    return collectSynchronously(self.publisher
      .markPeaks(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
      .filter({ $0.isPeak }))
  }

  public func markPeaksAndTransform(minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> [DerivedSample<Element>]
  where Element : PeakAwareSample {
    return collectSynchronously(self.publisher
      .markPeaksAndTransform(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy))
  }
  public func filterPeaksAndTransform(minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> [DerivedSample<Element>]
  where Element : PeakAwareSample {
    return collectSynchronously(self.publisher
      .markPeaksAndTransform(minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
      .filter({ $0.isPeak }))
  }
}

fileprivate func collectSynchronously<P: Publisher>(_ publisher: P) -> [P.Output] where P.Failure == Never {
  var output = [P.Output]()
  var finished = false
  let cancellable = publisher.sink(receiveCompletion: { _ in finished = true }, receiveValue: { output.append($0) })
  cancellable.cancel()
  precondition(finished, "peak detection over an array must complete synchronously")
  return output
}

//fileprivate class PeakableSourcedPoint2D<Sample : SignalSample> : DerivedSample<Sample> {
//  var isPeakable : Bool
//
//  required init(source: Sample) {
//    isPeakable = false
//    super.init(source: source)
//  }
//  required init(original: DerivedSample<Sample>, x:Double, y:Double) {
//    self.isPeakable = (original as? PeakableSourcedPoint2D<Sample>)?.isPeakable ?? false
//    super.init(original: original, x: x, y: y)
//  }
//}

/// Centred moving average over `size` points; near the ends of the stream the window is clipped.
fileprivate func movingAverageScan<T: SignalSample, P: Publisher>(_ subject: P, _ size: Int) -> AnyPublisher<P.Output, P.Failure>
where P.Output : DerivedSample<T> {
  if (size <= 1) {
    return subject.eraseToAnyPublisher()
  }
  return centeredWindows(subject, before: (size - 1) / 2, after: size / 2)
    .map({ (window: [P.Output], center: Int) in
      window[center].with(value: window.reduce(0, { $0 + $1.value }) / Double(window.count))
    })
    .eraseToAnyPublisher()
}

/// Marks points that are the maximum within `lag` points on either side. With `threshold > 0`, a
/// maximum must also rise more than `threshold` above the lowest point in that same span.
fileprivate func differencePeakFinder<T: PeakAwareSample, E>(
  _ subject: AnyPublisher<T, E>, lag: Int, threshold: Double
) -> AnyPublisher<T, E> {
  let maxima = SlidingMax(window: lag*2).apply(subject, { $0.value })
  let tagged : AnyPublisher<(max: Bool, element: T), E>
  if threshold > 0 {
    tagged = centeredWindows(maxima, before: lag, after: lag)
      .map { (window: [(max: Bool, element: T)], center: Int) in
        let (isMax, element) = window[center]
        guard isMax else { return (max: false, element: element) }
        let lowest = window.map { $0.element.value }.min()!
        return (max: element.value - lowest > threshold, element: element)
      }
      .eraseToAnyPublisher()
  } else {
    tagged = maxima
  }
  return tagged
    .map { tuple in
      var ( max, element ) = tuple
      if max {
        element.setPeak()
      }
      return element
    }
    .eraseToAnyPublisher()
}

/// Marks the last high point before each significant fall: the highest point, within `minimumPeriod`
/// points, among samples that drop more than `thresholdStdDev` standard deviations below the recent
/// mean. In raw camera brightness every beat starts with such a fall, so this finds the brightness
/// maximum at the start of each beat. A signal whose beats rise sharply and fall slowly (an inverted,
/// "upright" PPG) has no significant falls; invert it first or use `.difference`.
fileprivate func significantChangePeakFinder<P : Publisher, Sample : PeakAwareSample>(
  subject : P, minimumPeriod: Int, maximumPeriod: Int, thresholdStdDev: Double, influence: Double
) -> AnyPublisher<P.Output, P.Failure>
where P.Output : DerivedSample<Sample> {

  let detector = SignificantChangeDetector(lag: max(1, minimumPeriod / 2), thresholdStdDev: thresholdStdDev, influence: influence)

  #if DEBUG
  NSLog("minimumPeriod: \(minimumPeriod); maximumPeriod: \(maximumPeriod)")
  #endif

  let hotseat = max(0, minimumPeriod / 2)
  let withSignal = subject.map({ p -> (Int, P.Output) in (detector.receive(p.value), p) })
  return centeredWindows(withSignal, before: hotseat, after: max(0, minimumPeriod - 1 - hotseat))
    .map({ (window : [(Int, P.Output)], center: Int) in
      let (signal, out) = window[center]
      if signal < 0 {
        // the first of the highest significantly-lowered points in the window
        let highest = window.indices
          .filter { window[$0].0 < 0 }
          .max(by: { window[$0].1.value < window[$1].1.value })!
        if highest == center {
          out.setPeak()
        }
      }
      return out
    })
    .eraseToAnyPublisher()
}

fileprivate func pipeline<P: Publisher>(_ subject: P, minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) -> AnyPublisher<DerivedSample<P.Output>, P.Failure> where P.Output : PeakAware {
  let wrapped = subject.map({ DerivedSample<P.Output>(source: $0) })
  
  let smoothed : AnyPublisher<DerivedSample<P.Output>, P.Failure>
  switch strategy.smoothing {
  case .none:
    smoothed = wrapped.eraseToAnyPublisher()
  case .movingAverage(let window):
    smoothed = movingAverageScan(wrapped, window)
  case .bandpass(let samplingHz, let lowHz, let highHz, let sections):
    smoothed = wrapped
      .filtered(by: LeadingDCRemoval())
      .filtered(by: ButterworthBandPass(lowHz: lowHz, highHz: highHz, sections: sections, sampleHz: samplingHz))
  case .wavelet:
    smoothed = waveletRebuild(wrapped)
  }
  
  let tagged : AnyPublisher<DerivedSample<P.Output>, P.Failure>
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

public class PeakDetector<Input : PeakAwareSample, Failure : Error> : Publisher {
  public typealias Output = Input
  fileprivate let publisher : AnyPublisher<Output, Failure>
  
  fileprivate init<P: Publisher>(_ upstream: P, minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) where P.Failure == Failure, P.Output == Input {
    // Built per subscription: the filters and detectors are stateful.
    self.publisher = Deferred {
      pipeline(upstream, minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
    }
    .map({ $0.source })
    .eraseToAnyPublisher()
  }
  
  public func receive<S>(subscriber: S)
    where S : Subscriber, Failure == S.Failure, Output == S.Input {
    publisher.subscribe(subscriber)
  }
}

public class TransformingPeakDetector<Input : PeakAwareSample, Failure : Error> : Publisher {
  public typealias Output = DerivedSample<Input>
  fileprivate let publisher : AnyPublisher<Output, Failure>
  
  fileprivate init<P: Publisher>(_ upstream: P, minimumPeriod: Int, maximumPeriod: Int, strategy: PeakDetectionStrategy) where P.Failure == Failure, P.Output == Input {
    // Built per subscription: the filters and detectors are stateful.
    self.publisher = Deferred {
      pipeline(upstream, minimumPeriod: minimumPeriod, maximumPeriod: maximumPeriod, strategy: strategy)
    }
    .eraseToAnyPublisher()
  }
  
  public func receive<S>(subscriber: S)
    where S : Subscriber, Failure == S.Failure, Output == S.Input {
    publisher.subscribe(subscriber)
  }
}
