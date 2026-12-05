// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine

fileprivate let queue = DispatchQueue(label: "collectBlocking", attributes: .concurrent)

extension Publisher {
  public func collectBlocking(timeout: DispatchTime) -> ([Output]?, Subscribers.Completion<Failure>)? {
    let semaphore = DispatchSemaphore(value: 0)
    var output : [Output]?
    var completion : Subscribers.Completion<Failure>?
    var cancel : AnyCancellable?
    queue.async {
      cancel = self.collect()
        .sink(receiveCompletion: {
          completion = $0
          semaphore.signal()
        }, receiveValue: {
          output = $0
        })
    }
    switch (semaphore.wait(timeout: timeout)) {
    case .success:
      return (output, completion!)
    //case .timedOut:
    default:
      cancel?.cancel()
      return nil
    }
  }
  
  public func collect(until: @escaping (Output) -> Bool) -> BatchingPublisher<Output, Failure> {
    return BatchingPublisher(upstream: self, until: until)
  }
  
}


public class BatchingPublisher<T, E : Error> : Publisher {
  public typealias Output = [T]
  public typealias Failure = E
  
  public let upstreamSubject = PassthroughSubject<T, E>()
  public let downstreamPublisher : AnyPublisher<[T], E>
  public let upstream : AnyPublisher<T, E>
  public var subscriberCount : Int = 0
  public var cancel : AnyCancellable? = nil
  
  public init<P : Publisher>(upstream : P, until: @escaping (T) -> Bool) where P.Failure == E, P.Output == T {
    self.upstream = upstream.eraseToAnyPublisher()
    downstreamPublisher = BatchingPublisher.makeBatched(upstreamSubject, until)
  }
  
  fileprivate static func makeBatched(_ upstream: PassthroughSubject<T, E>, _ until: @escaping (T) -> Bool) -> AnyPublisher<[T], E> {
    var pending = [T]()
    return upstream.compactMap({ (item : T) -> [T]? in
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
    .eraseToAnyPublisher()
  }
  
  public func receive<S>(subscriber: S) where S : Subscriber, E == S.Failure, [T] == S.Input {
    subscriberCount += 1
    downstreamPublisher.subscribe(BatchedSubscriber(downstream: subscriber, onRemove: self.subscriberRemoved))
    if cancel == nil {
      cancel = upstream.subscribe(upstreamSubject)
    }
  }
  
  fileprivate func subscriberRemoved() {
    subscriberCount -= 1
    if (subscriberCount == 0) {
      cancel?.cancel()
      cancel = nil
    }
  }
  
  public class BatchedSubscriber : Subscriber {
    public typealias Input = [T]
    public typealias Failure = E
    
    public let downstream : AnySubscriber<[T], E>
    public let onRemove : () -> Void
    
    public init <S: Subscriber>(downstream: S, onRemove: @escaping () -> Void) where S.Input == Input, S.Failure == Failure {
      self.downstream = AnySubscriber(downstream)
      self.onRemove = onRemove
    }
    
    public func receive(subscription: Subscription) {
      downstream.receive(subscription: BatchedSubscription(upstream: subscription, onRemove: onRemove))
    }
    
    public func receive(_ input: [T]) -> Subscribers.Demand {
      return downstream.receive(input)
    }
    
    public func receive(completion: Subscribers.Completion<E>) {
      downstream.receive(completion: completion)
    }
  }
  
  public class BatchedSubscription : Subscription {
    public let upstream : Subscription
    public let onRemove : () -> Void
    public init(upstream: Subscription, onRemove: @escaping () -> Void) {
      self.upstream = upstream
      self.onRemove = onRemove
    }
    public func request(_ demand: Subscribers.Demand) {
      upstream.request(demand)
    }
    
    public func cancel() {
      upstream.cancel()
      onRemove()
    }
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

