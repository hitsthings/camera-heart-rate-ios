// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine

fileprivate let queue = DispatchQueue(label: "collectBlocking", attributes: .concurrent)

extension Publisher {
  /// Subscribes on a background queue and waits for the publisher to finish, returning everything it
  /// emitted and how it completed, or nil on timeout (the subscription is then cancelled).
  ///
  /// Blocks the calling thread: do not call it on a queue the publisher delivers on (such as the
  /// main queue for a publisher that uses `receive(on: DispatchQueue.main)`).
  public func collectBlocking(timeout: DispatchTime) -> ([Output]?, Subscribers.Completion<Failure>)? {
    let semaphore = DispatchSemaphore(value: 0)
    let lock = NSLock()
    var output : [Output]?
    var completion : Subscribers.Completion<Failure>?
    var upstreamSubscription : Subscription?
    var timedOut = false
    var cancellable : AnyCancellable?
    queue.async {
      // Grab the upstream subscription before any values flow, so a timeout can cancel it even
      // while a synchronous upstream is still emitting on this queue.
      let c = self
        .handleEvents(receiveSubscription: { subscription in
          lock.lock()
          upstreamSubscription = subscription
          let cancelNow = timedOut
          lock.unlock()
          if cancelNow { subscription.cancel() }
        })
        .collect()
        .sink(receiveCompletion: {
          lock.lock(); completion = $0; lock.unlock()
          semaphore.signal()
        }, receiveValue: {
          lock.lock(); output = $0; lock.unlock()
        })
      lock.lock(); cancellable = c; lock.unlock()
    }
    switch (semaphore.wait(timeout: timeout)) {
    case .success:
      lock.lock(); defer { lock.unlock() }
      return (output, completion!)
    default:
      lock.lock()
      timedOut = true
      let subscription = upstreamSubscription
      let c = cancellable
      lock.unlock()
      subscription?.cancel()
      c?.cancel()
      return nil
    }
  }

  /// Batches elements: a new batch starts at every element for which `until` returns true, and
  /// the final batch is emitted when the upstream finishes.
  public func collect(until: @escaping (Output) -> Bool) -> BatchingPublisher<Output, Failure> {
    return BatchingPublisher(upstream: self, until: until)
  }

}


/// See `Publisher.collect(until:)`. Each subscription batches independently.
public class BatchingPublisher<T, E : Error> : Publisher {
  public typealias Output = [T]
  public typealias Failure = E

  public let upstream : AnyPublisher<T, E>
  public let until : (T) -> Bool

  public init<P : Publisher>(upstream : P, until: @escaping (T) -> Bool) where P.Failure == E, P.Output == T {
    self.upstream = upstream.eraseToAnyPublisher()
    self.until = until
  }

  public func receive<S>(subscriber: S) where S : Subscriber, E == S.Failure, [T] == S.Input {
    let until = self.until
    var pending = [T]()
    upstream
      .compactMap({ (item : T) -> [T]? in
        var finished : [T]? = nil
        if until(item) {
          if !pending.isEmpty {
            finished = pending
          }
          pending = [T]()
        }
        pending.append(item)
        return finished
      })
      .append(Deferred { Publishers.Sequence<[[T]], E>(sequence: pending.isEmpty ? [] : [pending]) })
      .receive(subscriber: subscriber)
  }
}


public struct SegmentedWithBoundary<S : Sequence> : IteratorProtocol, Sequence, LazySequenceProtocol {
  private var nextElement : S.Element?
  private var baseIterator : S.Iterator
  private let isBoundary : (S.Element) -> Bool

  public init(base : S, isBoundary : @escaping (S.Element) -> Bool) {
    self.baseIterator = base.makeIterator()
    self.nextElement = self.baseIterator.next()
    self.isBoundary = isBoundary
  }

  public mutating func next() -> [S.Element]? {
    guard let first = nextElement else {
      return nil
    }
    var segment = [S.Element]()
    segment.append(first)
    
    while true {
      nextElement = baseIterator.next()
      guard let next = nextElement else {
        return segment
      }
      segment.append(next)
      if (isBoundary(next)) {
        return segment
      }
    }
  }
}

extension RandomAccessCollection {
    /// Finds such index N that predicate is true for all elements up to
    /// but not including the index N, and is false for all elements
    /// starting with index N.
    /// Behavior is undefined if there is no such N.
    public func binarySearch(predicate: (Element) -> Bool) -> Index {
        var low = startIndex
        var high = endIndex
        while low != high {
            let mid = index(low, offsetBy: distance(from: low, to: high)/2)
            if predicate(self[mid]) {
                low = index(after: mid)
            } else {
                high = mid
            }
        }
        return low
    }
  
  @inlinable public func maxIndex(by areInIncreasingOrder: (Element, Element) -> Bool) -> Index? {
    if (isEmpty) {
      return nil
    }
    var maxI = startIndex
    var i = index(after: maxI)
    while(i < endIndex) {
      if (areInIncreasingOrder(self[maxI], self[i])) {
        maxI = i
      }
      i = index(after: i)
    }
    return maxI
  }
}

extension Sequence {
  /**
   Similar to split but the boundary is included in _both_ sides. so [1,2,3,4,5].segment(on: { $0 % 2 == 0 }) would return
   */
  @inlinable public func segment(on isBoundary: @escaping (Element) -> Bool) -> SegmentedWithBoundary<Self> {
    return SegmentedWithBoundary(base: self, isBoundary: isBoundary)
  }
}

