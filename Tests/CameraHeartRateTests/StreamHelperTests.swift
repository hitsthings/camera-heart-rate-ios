// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
import Combine
@testable import CameraHeartRate

private func describe<T>(_ tuple: (T?, T?)) -> String { "\(tuple.0.map { "\($0)" } ?? "-") \(tuple.1.map { "\($0)" } ?? "-")" }

final class StreamHelperTests: XCTestCase {

  // MARK: small fixed windows

  func testPairsCoverEveryNeighbourIncludingTheEdges() {
    let pairs: [(Int?, Int?)] = collectSync(windowing2([1, 2, 3].publisher))
    XCTAssertEqual(pairs.map(describe), ["- 1", "1 2", "2 3", "3 -", "- -"])
    let full: [(Int, Int)] = collectSync(fullWindows(windowing2([1, 2, 3].publisher)))
    XCTAssertEqual(full.map { [$0.0, $0.1] }, [[1, 2], [2, 3]])
  }

  func testTriplesAndQuadruplesOnlyCountWhenComplete() {
    let triples: [(Int?, Int?, Int?)] = collectSync(windowing3([1, 2, 3, 4].publisher))
    XCTAssertEqual(triples.count, 7, "one per element plus three to flush")
    let fullTriples: [(Int, Int, Int)] = collectSync(fullWindows(windowing3([1, 2, 3, 4].publisher)))
    XCTAssertEqual(fullTriples.map { [$0.0, $0.1, $0.2] }, [[1, 2, 3], [2, 3, 4]])

    let fullQuads: [(Int, Int, Int, Int)] = collectSync(fullWindows(windowing4([1, 2, 3, 4, 5].publisher)))
    XCTAssertEqual(fullQuads.map { [$0.0, $0.1, $0.2, $0.3] }, [[1, 2, 3, 4], [2, 3, 4, 5]])
    let none: [(Int, Int, Int, Int)] = collectSync(fullWindows(windowing4([1, 2, 3].publisher)))
    XCTAssertTrue(none.isEmpty, "too short for a whole window")
  }

  // MARK: WindowingArray

  func testAWindowingArrayKeepsTheNewestElementsInOrder() {
    var window = WindowingArray<[Int]>(repeating: 0, count: 3)
    XCTAssertEqual(Array(window), [0, 0, 0])
    for i in 1...5 { window.append(i) }
    XCTAssertEqual(Array(window), [3, 4, 5])
    XCTAssertEqual(window.count, 3)
    XCTAssertEqual(window[window.startIndex], 3, "the oldest element comes first")
    XCTAssertEqual(window[window.index(before: window.endIndex)], 5)

    window[window.startIndex] = 30
    XCTAssertEqual(Array(window), [30, 4, 5])

    let wrapped = WindowingArray([7, 8, 9])
    XCTAssertEqual(Array(wrapped), [7, 8, 9])
  }

  // MARK: collection helpers

  func testSegmentingSharesEachBoundaryBetweenNeighbours() {
    // a boundary ends one segment and starts the next
    XCTAssertEqual(Array([1, 2, 10, 3, 20, 4].segment(on: { $0 >= 10 })), [[1, 2, 10], [10, 3, 20], [20, 4]])
    XCTAssertEqual(Array([10, 1].segment(on: { $0 >= 10 })), [[10, 1]], "the first element never ends a segment by itself")
    XCTAssertEqual(Array([Int]().segment(on: { _ in true })), [])
  }

  func testBinarySearchFindsThePartitionPoint() {
    let sorted = [1, 3, 5, 7, 9]
    XCTAssertEqual(sorted.binarySearch(predicate: { $0 < 6 }), 3)
    XCTAssertEqual(sorted.binarySearch(predicate: { $0 < 0 }), 0)
    XCTAssertEqual(sorted.binarySearch(predicate: { $0 < 100 }), 5)
    XCTAssertEqual([Int]().binarySearch(predicate: { _ in true }), 0)
  }

  func testMaxIndexPrefersTheFirstOfEqualMaxima() {
    XCTAssertEqual([3, 9, 2, 9].maxIndex(by: <), 1)
    XCTAssertEqual([4].maxIndex(by: <), 0)
    XCTAssertNil([Int]().maxIndex(by: <))
  }

  // MARK: blocking collection and batching

  func testCollectBlockingReturnsValuesAndCompletion() throws {
    let result = try XCTUnwrap([1, 2, 3].publisher.collectBlocking(timeout: .now() + 1))
    XCTAssertEqual(result.0, [1, 2, 3])
    guard case .finished = result.1 else { return XCTFail("expected a finished completion") }

    struct Boom: Error {}
    let failed = try XCTUnwrap(Fail<Int, Boom>(error: Boom()).collectBlocking(timeout: .now() + 1))
    XCTAssertNil(failed.0)
    guard case .failure = failed.1 else { return XCTFail("expected the failure") }
  }

  func testCollectBlockingGivesUpAtTheTimeout() {
    let never = Empty<Int, Never>(completeImmediately: false)
    let start = Date()
    XCTAssertNil(never.collectBlocking(timeout: .now() + 0.1))
    XCTAssertLessThan(Date().timeIntervalSince(start), 2)
  }

  func testCollectUntilBatchesAtBoundaries() {
    // the final batch is a known bug on main (see StreamTests); only the batches before it are checked here
    let subject = PassthroughSubject<Int, Never>()
    var batches = [[Int]]()
    let c = subject.collect(until: { $0 % 10 == 0 }).sink { batches.append($0) }
    [1, 2, 10, 11, 20].forEach(subject.send)
    XCTAssertEqual(batches, [[1, 2], [10, 11]])
    c.cancel()
    subject.send(30)
    XCTAssertEqual(batches, [[1, 2], [10, 11]], "nothing arrives after cancelling")
  }
}
