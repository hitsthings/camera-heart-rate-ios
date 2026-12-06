// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
import Combine
@testable import CameraHeartRate

final class DroppedFrameRangeTests: XCTestCase {

  private func ranges(droppedAtMs: [Double], fps: Double) throws -> [DroppedFrameRange] {
    let frames = droppedAtMs.map(DroppedFrameInfo.init(timeMs:)).publisher.setFailureType(to: Never.self)
    let result = frames.droppedFrameRanges(framesPerSecond: fps).collectBlocking(timeout: .now() + 2)
    return try XCTUnwrap(result?.0, "droppedFrameRanges timed out")
  }

  func testRangeEndsOneFrameAfterLastDroppedFrame() throws {
    // Two drops back to back at 30 fps, then a separate drop 3 s later.
    let out = try ranges(droppedAtMs: [5000, 5033.3, 8000], fps: 30)

    let first = try XCTUnwrap(out.first)
    XCTAssertEqual(first.count, 2)
    XCTAssertEqual(first.startMs, 5000, accuracy: 1e-9)
    // last drop at 5033.3 ms + one 33.3 ms frame = 5066.7 ms
    XCTAssertEqual(first.endMs, 5033.3 + 1000.0 / 30, accuracy: 1e-9)
    XCTAssertEqual(first.durationMs, 2000.0 / 30, accuracy: 1, "two frames' worth of time")
  }

  func testSingleDroppedFrameLastsOneFrame() throws {
    let out = try ranges(droppedAtMs: [2000, 6000], fps: 60)

    let first = try XCTUnwrap(out.first)
    XCTAssertEqual(first.count, 1)
    XCTAssertEqual(first.durationMs, 1000.0 / 60, accuracy: 1e-9)
  }

  func testTheLastRangeIsReported() throws {
    try skipKnownBug("collect(until:) drops the final batch, so the last dropped-frame range is lost")
    let single = try ranges(droppedAtMs: [5000, 5033.3], fps: 30)
    XCTAssertEqual(single.map(\.count), [2], "a session with one burst of drops")

    let two = try ranges(droppedAtMs: [5000, 5033.3, 8000], fps: 30)
    XCTAssertEqual(two.map(\.count), [2, 1])
    XCTAssertEqual(two[1].startMs, 8000, accuracy: 1e-9)
  }

  func testRangesCanBeSubscribedTwice() throws {
    try skipKnownBug("droppedFrameRanges keeps its batching state across subscriptions")
    let frames = [5000, 5033.3, 8000].map(DroppedFrameInfo.init(timeMs:)).publisher.setFailureType(to: Never.self)
    let publisher = frames.droppedFrameRanges(framesPerSecond: 30)
    let first = try XCTUnwrap(publisher.collectBlocking(timeout: .now() + 2)?.0)
    let second = try XCTUnwrap(publisher.collectBlocking(timeout: .now() + 2)?.0)
    XCTAssertEqual(first.map(\.startMs), second.map(\.startMs))
  }
}
