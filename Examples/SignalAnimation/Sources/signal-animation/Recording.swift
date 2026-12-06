// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine
import CameraHeartRateCapture

/// Everything the session produced for one video, gathered so it can be drawn at any moment.
struct Recording {
  struct RawSample {
    let timeMs: Double
    /// The value the pipeline starts from: the mean of the session's colour channels.
    let value: Double
    /// The frame's mean colour, 0–1 per channel.
    let red, green, blue: Double
  }

  struct TimedQuality {
    /// When the reading was made: the latest signal point before it.
    let timeMs: Double
    let reading: QualityReading
  }

  var raw = [RawSample]()
  var signal = [SignalPoint]()
  var beats = [Beat]()
  var quality = [TimedQuality]()
  var summary: SessionSummary?

  var durationMs: Double { raw.last?.timeMs ?? 0 }
}

/// A frame source that hands each frame to the session together with its time, so the session's
/// `reduce` closure can record the raw signal against the same clock the session uses.
private struct TimedFrames<Source: FrameSource>: FrameSource {
  typealias Frame = (frame: Source.Frame, seconds: Double)
  let source: Source
  var framesPerSecond: Double { source.framesPerSecond }

  func frames() -> AnyPublisher<FrameEvent<Frame>, Error> {
    source.frames()
      .map { event -> FrameEvent<Frame> in
        switch event {
        case let .frame(frame, seconds): return .frame((frame, seconds), seconds: seconds)
        case let .dropped(seconds): return .dropped(seconds: seconds)
        }
      }
      .eraseToAnyPublisher()
  }
}

/// Runs the video through a `HeartRateSession` as fast as it decodes, and records every output.
func record(video url: URL, timeout: TimeInterval = 300) throws -> Recording {
  let source = TimedFrames(source: try VideoFileFrameSource(url: url))
  let options = HeartRateSession.Options()
  let channels = options.channels
  let reducer = ColorStatReducer()

  let lock = NSLock()
  var recording = Recording()
  var firstSeconds: Double?

  let session = HeartRateSession(source: source, options: options) { timed -> ColorStat? in
    guard let stat = reducer.colorStat(of: timed.frame) else { return nil }
    let mean = stat.mean
    let value = channels.map { channel -> Double in
      switch channel {
      case .red: return mean.red
      case .green: return mean.green
      case .blue: return mean.blue
      }
    }.reduce(0, +) / Double(channels.count)
    lock.lock()
    let origin = firstSeconds ?? timed.seconds
    firstSeconds = origin
    recording.raw.append(.init(timeMs: (timed.seconds - origin) * 1000, value: value,
                               red: mean.red, green: mean.green, blue: mean.blue))
    lock.unlock()
    return stat
  }

  // Every output is delivered on the session's serial queue, so a quality reading arrives right after
  // the signal point that completed its window: that point's time is when the reading was made.
  var lastSignalMs = 0.0
  var subscriptions = Set<AnyCancellable>()
  session.signal.sink(receiveCompletion: { _ in }, receiveValue: { point in
    lock.lock(); recording.signal.append(point); lastSignalMs = point.timeMs; lock.unlock()
  }).store(in: &subscriptions)
  session.beats.sink(receiveCompletion: { _ in }, receiveValue: { beat in
    lock.lock(); recording.beats.append(beat); lock.unlock()
  }).store(in: &subscriptions)
  session.quality.sink(receiveCompletion: { _ in }, receiveValue: { reading in
    lock.lock(); recording.quality.append(.init(timeMs: lastSignalMs, reading: reading)); lock.unlock()
  }).store(in: &subscriptions)

  let done = DispatchSemaphore(value: 0)
  var failure: Error?
  session.summary.sink(receiveCompletion: { completion in
    if case let .failure(error) = completion { failure = error }
    done.signal()
  }, receiveValue: { summary in
    lock.lock(); recording.summary = summary; lock.unlock()
  }).store(in: &subscriptions)

  try session.start()
  guard done.wait(timeout: .now() + timeout) == .success else {
    throw RecordingError.timedOut
  }
  if let failure { throw failure }
  lock.lock(); defer { lock.unlock() }
  return recording
}

enum RecordingError: Error, CustomStringConvertible {
  case timedOut
  var description: String { "the video did not finish processing in time" }
}
