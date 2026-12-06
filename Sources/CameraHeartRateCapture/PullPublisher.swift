// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine

/// Publishes values pulled one at a time from a blocking `next` function on a queue of its own,
/// only as fast as they are demanded. Cancelling takes effect before the next value is pulled,
/// even while the queue is busy delivering.
///
/// Each subscription calls `makeNext` for a fresh reader. `next` returns a value, a failure, or `nil`
/// at the end; `onCancel` releases the reader if the subscriber stops early.
struct PullPublisher<Output>: Publisher {
  typealias Failure = Error
  typealias Reader = (next: () -> Result<Output, Error>?, onCancel: () -> Void)

  let label: String
  let makeNext: () throws -> Reader

  func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Error {
    let reader: Reader
    do {
      reader = try makeNext()
    } catch {
      subscriber.receive(subscription: Subscriptions.empty)
      subscriber.receive(completion: .failure(error))
      return
    }
    subscriber.receive(subscription: PullSubscription(subscriber, reader, DispatchQueue(label: label)))
  }
}

private final class PullSubscription<Output, S: Subscriber>: Subscription where S.Input == Output, S.Failure == Error {
  private let lock = NSLock()
  private var subscriber: S?
  private var demand = Subscribers.Demand.none
  private var draining = false
  private let reader: PullPublisher<Output>.Reader
  private let queue: DispatchQueue

  init(_ subscriber: S, _ reader: PullPublisher<Output>.Reader, _ queue: DispatchQueue) {
    self.subscriber = subscriber
    self.reader = reader
    self.queue = queue
  }

  func request(_ more: Subscribers.Demand) {
    lock.lock()
    demand += more
    let start = !draining && subscriber != nil && demand > 0
    if start { draining = true }
    lock.unlock()
    if start { queue.async { self.drain() } }
  }

  func cancel() {
    lock.lock()
    let wasActive = subscriber != nil
    subscriber = nil
    lock.unlock()
    if wasActive { reader.onCancel() }
  }

  private func drain() {
    while true {
      lock.lock()
      guard let subscriber, demand > 0 else {
        draining = false
        lock.unlock()
        return
      }
      demand -= 1
      lock.unlock()

      switch reader.next() {
      case .success(let value)?:
        lock.lock()
        let active = self.subscriber != nil
        lock.unlock()
        guard active else { return }
        let more = subscriber.receive(value)
        lock.lock()
        demand += more
        lock.unlock()
      case .failure(let error)?:
        finish(subscriber, .failure(error))
        return
      case nil:
        finish(subscriber, .finished)
        return
      }
    }
  }

  private func finish(_ subscriber: S, _ completion: Subscribers.Completion<Error>) {
    lock.lock()
    let active = self.subscriber != nil
    self.subscriber = nil
    lock.unlock()
    if active { subscriber.receive(completion: completion) }
  }
}
