// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
import Combine
@testable import CameraHeartRate

final class StreamTests: XCTestCase {

  func testWindowingOfSizeEmitsEachFullWindowOnce() throws {
    try skipKnownBug("windowing(size:) repeats the last full window")
    let windows: [[Int]] = collectSync(windowing(publisher: [1, 2, 3, 4, 5].publisher, size: 3))
    XCTAssertEqual(windows, [[1, 2, 3], [2, 3, 4], [3, 4, 5]])
  }

  func testWindowingOfMaxSizeShrinksAfterTheLastFullWindow() throws {
    try skipKnownBug("windowing(maxSize:) repeats the last full window")
    let windows: [[Int]] = collectSync(windowing(publisher: [1, 2, 3, 4, 5].publisher, maxSize: 3))
    XCTAssertEqual(windows, [[1], [1, 2], [1, 2, 3], [2, 3, 4], [3, 4, 5], [4, 5], [5]])
  }

  func testDelayByEmitsEveryElement() throws {
    try skipKnownBug("delayBy traps on its first element")
    let publisher = [1, 2, 3, 4].publisher.eraseToAnyPublisher()
    XCTAssertEqual(collectSync(delayBy(by: 2, publisher)), [1, 2, 3, 4])
    XCTAssertEqual(collectSync(delayBy(by: 0, publisher)), [1, 2, 3, 4])
  }

  func testCollectUntilFlushesTheFinalBatch() throws {
    try skipKnownBug("collect(until:) drops the final batch")
    let batches = collectSync([1, 2, 10, 11, 20].publisher.collect(until: { $0 % 10 == 0 }))
    XCTAssertEqual(batches, [[1, 2], [10, 11], [20]])
  }

  func testCollectUntilCanBeSubscribedTwice() throws {
    try skipKnownBug("collect(until:) keeps its batch across subscriptions")
    let publisher = [1, 2, 10, 11].publisher.collect(until: { $0 % 10 == 0 })
    XCTAssertEqual(collectSync(publisher), [[1, 2], [10, 11]])
    XCTAssertEqual(collectSync(publisher), [[1, 2], [10, 11]])
  }

  func testCollectBlockingCancelsTheUpstreamOnTimeout() throws {
    try skipKnownBug("collectBlocking leaves the upstream running after a timeout")
    let counter = Counter()
    let slow = (0..<100_000).publisher.eraseToAnyPublisher().map { x -> Int in
      counter.increment()
      usleep(200)
      return x
    }
    XCTAssertNil(slow.collectBlocking(timeout: .now() + 0.05), "should time out")
    let atTimeout = counter.value
    usleep(300_000)
    XCTAssertLessThanOrEqual(counter.value - atTimeout, 2, "upstream kept running after the timeout")
  }
}

final class Counter {
  private let lock = NSLock()
  private var _value = 0
  var value: Int { lock.lock(); defer { lock.unlock() }; return _value }
  func increment() { lock.lock(); _value += 1; lock.unlock() }
}
