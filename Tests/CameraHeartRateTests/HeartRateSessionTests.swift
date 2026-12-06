// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
import Combine
@testable import CameraHeartRate

/// A frame source backed by any publisher, counting how often it is started and stopped.
final class TestFrameSource<Frame>: FrameSource {
  let framesPerSecond: Double
  private let publisher: AnyPublisher<FrameEvent<Frame>, Error>
  private(set) var subscriptions = 0
  private(set) var cancellations = 0

  init<P: Publisher>(fps: Double, _ publisher: P) where P.Output == FrameEvent<Frame>, P.Failure == Error {
    self.framesPerSecond = fps
    self.publisher = publisher.eraseToAnyPublisher()
  }

  func frames() -> AnyPublisher<FrameEvent<Frame>, Error> {
    publisher.handleEvents(receiveSubscription: { _ in self.subscriptions += 1 },
                           receiveCancel: { self.cancellations += 1 })
      .eraseToAnyPublisher()
  }
}

struct TestError: Error, Equatable {}

/// Everything a session emitted, collected until its summary arrives (or fails).
final class SessionRecording {
  private let lock = NSLock()
  private var _beats = [Beat]()
  private var _signal = [SignalPoint]()
  private var _quality = [QualityReading]()
  private var _summary: NSDictionary?
  private var _beatsCompletion: Subscribers.Completion<Error>?
  private var _summaryCompletion: Subscribers.Completion<Error>?
  private var cancellables = Set<AnyCancellable>()
  let done = XCTestExpectation(description: "summary or failure")

  var beats: [Beat] { lock.lock(); defer { lock.unlock() }; return _beats }
  var signal: [SignalPoint] { lock.lock(); defer { lock.unlock() }; return _signal }
  var quality: [QualityReading] { lock.lock(); defer { lock.unlock() }; return _quality }
  var summary: NSDictionary? { lock.lock(); defer { lock.unlock() }; return _summary }
  var beatsCompletion: Subscribers.Completion<Error>? { lock.lock(); defer { lock.unlock() }; return _beatsCompletion }
  var summaryCompletion: Subscribers.Completion<Error>? { lock.lock(); defer { lock.unlock() }; return _summaryCompletion }

  init(_ session: HeartRateSession) {
    session.beats.sink(receiveCompletion: { c in self.locked { self._beatsCompletion = c } },
                       receiveValue: { b in self.locked { self._beats.append(b) } }).store(in: &cancellables)
    session.signal.sink(receiveCompletion: { _ in }, receiveValue: { p in self.locked { self._signal.append(p) } })
      .store(in: &cancellables)
    session.quality.sink(receiveCompletion: { _ in }, receiveValue: { q in self.locked { self._quality.append(q) } })
      .store(in: &cancellables)
    session.summary.sink(receiveCompletion: { c in
      self.locked { self._summaryCompletion = c }
      if case .failure = c { self.done.fulfill() }
    }, receiveValue: { s in
      self.locked { self._summary = s }
      self.done.fulfill()
    }).store(in: &cancellables)
  }

  private func locked(_ f: () -> Void) { lock.lock(); f(); lock.unlock() }
}

final class HeartRateSessionTests: XCTestCase {
  private let fps = 30.0

  /// Colour stats for a 60 bpm pulse lasting `seconds`, timestamped from `startSeconds`.
  private func pulseStats(seconds: Double, startSeconds: Double = 0) -> [FrameEvent<ColorStat>] {
    let durationMs = seconds * 1000
    return pulseTrain(peaksMs: regularPeaks(intervalMs: 1000, durationMs: durationMs, marginMs: 500), fps: fps, durationMs: durationMs)
      .map { .frame(stat(red: 0.6 + 0.1 * $0.value), seconds: startSeconds + $0.timeMs / 1000) }
  }

  private func stat(red: Double) -> ColorStat {
    let r = UInt8(red * 255)
    return ColorStat(rgb: RGBA(red: red, green: 0.05, blue: 0.05, alpha: 1),
                     minR: r &- 10, maxR: r &+ 5, minG: 10, maxG: 15, minB: 10, maxB: 15, minV: 75, maxV: 85)
  }

  private func statSession(_ source: TestFrameSource<ColorStat>, options: HeartRateSession.Options = .init()) -> HeartRateSession {
    HeartRateSession(source: source, options: options, reduce: { $0 })
  }

  private func bpm(_ summary: NSDictionary?, segment: Int = 0) -> Double? {
    let segments = summary?["segments"] as? [NSDictionary]
    guard let segments, segment < segments.count else { return nil }
    return (segments[segment]["stats"] as? NSDictionary)?["bpm"] as? Double
  }

  // MARK: end to end

  func testColourStatsBecomeBeatsQualityAndASummary() throws {
    let events = pulseStats(seconds: 20)
    let session = statSession(TestFrameSource(fps: fps, events.publisher.setFailureType(to: Error.self)))
    let recording = SessionRecording(session)
    try session.start()
    wait(for: [recording.done], timeout: 10)

    let beats = recording.beats
    XCTAssertGreaterThanOrEqual(beats.count, 17, "\(beats.map(\.timeMs))")
    XCTAssertNil(beats.first?.intervalMs, "the first beat has nothing to measure from")
    for beat in beats.dropFirst() {
      XCTAssertEqual(try XCTUnwrap(beat.intervalMs), 1000, accuracy: 40, "\(beats.map(\.timeMs))")
      XCTAssertEqual(try XCTUnwrap(beat.bpm), 60, accuracy: 3)
    }
    XCTAssertEqual(try XCTUnwrap(bpm(recording.summary)), 60, accuracy: 2)
    XCTAssertFalse(recording.quality.isEmpty)
    // one interpolated point between each pair of frames; the last two frames have no look-ahead
    let realTimeFrames = events.count - 2
    XCTAssertEqual(recording.signal.filter { !$0.isInterpolated }.count, realTimeFrames)
    XCTAssertEqual(recording.signal.filter(\.isInterpolated).count, realTimeFrames - 1)
    XCTAssertEqual(recording.beats.map(\.timeMs), recording.signal.filter(\.isPeak).map(\.timeMs))
    guard case .finished = recording.beatsCompletion else { return XCTFail("beats should finish with the source") }
  }

  func testPixelFramesAreReducedToColourStats() throws {
    let stats = pulseStats(seconds: 15)
    let images: [FrameEvent<PixelImage>] = stats.map { event in
      guard case let .frame(stat, seconds) = event else { fatalError() }
      let r = UInt8(stat.rgb.red * 255)
      return .frame(makeImage(width: 16, height: 12) { _, _ in (r, 13, 13) }, seconds: seconds)
    }
    let session = HeartRateSession(source: TestFrameSource(fps: fps, images.publisher.setFailureType(to: Error.self)))
    let recording = SessionRecording(session)
    try session.start()
    wait(for: [recording.done], timeout: 10)
    XCTAssertEqual(try XCTUnwrap(bpm(recording.summary)), 60, accuracy: 2)
  }

  func testTimesAreRelativeToTheFirstFrame() throws {
    // capture clocks rarely start at zero
    let session = statSession(TestFrameSource(fps: fps, pulseStats(seconds: 10, startSeconds: 86_400).publisher.setFailureType(to: Error.self)))
    let recording = SessionRecording(session)
    try session.start()
    wait(for: [recording.done], timeout: 10)
    XCTAssertEqual(recording.signal.first?.timeMs, 0)
    // the real-time signal stops two frames before the end (see `interpolating`)
    XCTAssertEqual(try XCTUnwrap(recording.signal.last?.timeMs), 10_000 - 3 * 1000 / fps, accuracy: 1e-6)
  }

  // MARK: lifecycle

  func testStopEndsALiveSessionAndMarksSplitTheSummary() throws {
    let camera = PassthroughSubject<FrameEvent<ColorStat>, Error>()
    let source = TestFrameSource(fps: fps, camera)
    let session = statSession(source)
    let recording = SessionRecording(session)
    XCTAssertEqual(source.subscriptions, 0, "nothing is read before start()")
    try session.start()
    XCTAssertEqual(source.subscriptions, 1)

    let events = pulseStats(seconds: 30)
    events.prefix(events.count / 2).forEach(camera.send)
    session.mark("half")
    events.suffix(from: events.count / 2).forEach(camera.send)
    session.stop()
    wait(for: [recording.done], timeout: 10)

    XCTAssertEqual(source.cancellations, 1, "stop() stops the source")
    let segments = try XCTUnwrap(recording.summary?["segments"] as? [NSDictionary])
    XCTAssertEqual(segments.count, 2)
    XCTAssertEqual((segments[0]["end"] as? NSDictionary)?["label"] as? String, "half")
    XCTAssertEqual(try XCTUnwrap(segments[0]["lengthMs"] as? Double), 15_000 - 1000 / fps, accuracy: 1e-6,
                   "the mark sits at the last frame received before it")
    XCTAssertEqual(try XCTUnwrap(bpm(recording.summary, segment: 0)), 60, accuracy: 2)
    XCTAssertEqual(try XCTUnwrap(bpm(recording.summary, segment: 1)), 60, accuracy: 2)
    guard case .finished = recording.beatsCompletion else { return XCTFail("beats should finish on stop()") }
  }

  func testMarksCanBePlacedAtAnExplicitTime() throws {
    let camera = PassthroughSubject<FrameEvent<ColorStat>, Error>()
    let session = statSession(TestFrameSource(fps: fps, camera))
    let recording = SessionRecording(session)
    try session.start()
    session.mark("later", atTimeMs: 4000)
    pulseStats(seconds: 6).forEach(camera.send)
    session.stop()
    wait(for: [recording.done], timeout: 10)
    let segments = try XCTUnwrap(recording.summary?["segments"] as? [NSDictionary])
    XCTAssertEqual((segments.first?["end"] as? NSDictionary)?["ms"] as? Double, 4000)
  }

  func testASessionRunsOnce() throws {
    let session = statSession(TestFrameSource(fps: fps, Empty<FrameEvent<ColorStat>, Error>(completeImmediately: false)))
    try session.start()
    XCTAssertThrowsError(try session.start()) { XCTAssertEqual($0 as? HeartRateSessionError, .alreadyStarted) }
    session.stop()
    session.stop() // harmless
    XCTAssertThrowsError(try session.start()) { XCTAssertEqual($0 as? HeartRateSessionError, .alreadyStarted) }
  }

  func testTheSummaryReachesLateSubscribers() throws {
    let session = statSession(TestFrameSource(fps: fps, pulseStats(seconds: 10).publisher.setFailureType(to: Error.self)))
    let early = SessionRecording(session)
    try session.start()
    wait(for: [early.done], timeout: 10)
    let late = SessionRecording(session)
    wait(for: [late.done], timeout: 1)
    XCTAssertNotNil(late.summary)
  }

  // MARK: failures and gaps

  func testASourceFailureFailsTheSession() throws {
    let camera = PassthroughSubject<FrameEvent<ColorStat>, Error>()
    let session = statSession(TestFrameSource(fps: fps, camera))
    let recording = SessionRecording(session)
    try session.start()
    pulseStats(seconds: 5).forEach(camera.send)
    camera.send(completion: .failure(TestError()))
    wait(for: [recording.done], timeout: 10)
    XCTAssertNil(recording.summary)
    guard case .failure(let e)? = recording.summaryCompletion else { return XCTFail("summary should fail") }
    XCTAssertEqual(e as? TestError, TestError())
    guard case .failure? = recording.beatsCompletion else { return XCTFail("beats should fail") }
  }

  func testDroppedAndUnreadableFramesAreReportedAsDroppedRanges() throws {
    var events = pulseStats(seconds: 20)
    // the capture pipeline drops 5 frames around 5 s ...
    for i in 150..<155 { events[i] = .dropped(seconds: events[i].seconds) }
    // ... and 3 frames around 12 s cannot be read
    let unreadable = Set(360..<363)
    var index = 0
    let session = HeartRateSession(source: TestFrameSource(fps: fps, events.publisher.setFailureType(to: Error.self)),
                                   reduce: { (stat: ColorStat) -> ColorStat? in
      defer { index += 1 }
      // the reducer only sees frames, so skip the dropped ones when counting
      return unreadable.contains(index + (index >= 150 ? 5 : 0)) ? nil : stat
    })
    let recording = SessionRecording(session)
    try session.start()
    wait(for: [recording.done], timeout: 10)
    let ranges = try XCTUnwrap(recording.summary?["droppedRanges"] as? [NSDictionary])
    XCTAssertEqual(ranges.count, 2, "\(ranges)")
    XCTAssertEqual(try XCTUnwrap(bpm(recording.summary)), 60, accuracy: 3)
  }
}
