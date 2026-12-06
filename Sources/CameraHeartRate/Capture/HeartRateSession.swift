// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine

/// A colour channel of the frame's mean colour.
public enum ColorChannel: CaseIterable {
  case red, green, blue
}

/// One point of the real-time pulse signal, for drawing a waveform.
public struct SignalPoint: Equatable {
  /// Milliseconds since the session's first frame.
  public let timeMs: Double
  /// The signal value after any smoothing the peak detector applies.
  public let value: Double
  public let isPeak: Bool
  /// Whether the point was interpolated between two frames rather than read from one.
  public let isInterpolated: Bool
}

/// A heart beat found in real time.
public struct Beat: Equatable {
  /// Milliseconds since the session's first frame.
  public let timeMs: Double
  /// Milliseconds since the previous beat, or `nil` for the first beat.
  public let intervalMs: Double?
  /// The instantaneous heart rate from `intervalMs`.
  public var bpm: Double? { intervalMs.map { 60_000 / $0 } }
}

/// How usable the signal is right now, and what the user could do to improve it.
public struct QualityReading: Equatable {
  /// 0 (unusable) to 1 (clean).
  public let quality: Double
  public let suggestion: PlacementSuggestion
}

public enum HeartRateSessionError: Error, Equatable {
  /// `start()` was called on a session that had already been started; sessions run once.
  case alreadyStarted
}

/// Turns a stream of frames into heart beats: the whole pipeline from frame to summary.
///
/// Subscribe to the outputs you want, then call `start()`; call `stop()` to end a live source such as
/// a camera (a finite source such as a file ends the session on its own). Each output is shared by all
/// its subscribers and delivered on the session's own serial queue: add `.receive(on: DispatchQueue.main)`
/// before updating UI.
///
/// - `signal`: the real-time pulse waveform, peaks marked. It ends two frames before the last frame,
///   which have no look-ahead to interpolate with (the summary uses every frame).
/// - `beats`: each beat as it is found, with the instantaneous rate.
/// - `quality`: a rolling quality score and finger-placement suggestion, every couple of seconds.
/// - `summary`: once the session ends, the full analysis from `summarize` as a `SessionSummary`
///   (per-segment BPM, RMSSD, quality, split at `mark`s). Late subscribers still receive it.
public final class HeartRateSession {
  public struct Options {
    /// The channels averaged into the signal. Red carries the strongest pulse through a fingertip.
    public var channels: [ColorChannel]
    /// Points interpolated between frames for the real-time outputs.
    public var realTimeInterpolation: Int
    /// Points interpolated between frames for the summary, which can afford more.
    public var summaryInterpolation: Int
    /// Whether the summary includes every processed point under `rawData`.
    public var includeRawData: Bool

    public init(channels: [ColorChannel] = [.red, .green], realTimeInterpolation: Int = 1,
                summaryInterpolation: Int = 7, includeRawData: Bool = false) {
      precondition(!channels.isEmpty, "choose at least one colour channel")
      self.channels = channels
      self.realTimeInterpolation = realTimeInterpolation
      self.summaryInterpolation = summaryInterpolation
      self.includeRawData = includeRawData
    }
  }

  public let framesPerSecond: Double
  public let options: Options

  public var signal: AnyPublisher<SignalPoint, Error> { signalSubject.eraseToAnyPublisher() }
  public var beats: AnyPublisher<Beat, Error> { beatSubject.eraseToAnyPublisher() }
  public var quality: AnyPublisher<QualityReading, Error> { qualitySubject.eraseToAnyPublisher() }
  public var summary: AnyPublisher<SessionSummary, Error> {
    summarySubject.compactMap { $0 }.first().eraseToAnyPublisher()
  }

  private let events: AnyPublisher<FrameEvent<ColorStat?>, Error>
  private let signalSubject = PassthroughSubject<SignalPoint, Error>()
  private let beatSubject = PassthroughSubject<Beat, Error>()
  private let qualitySubject = PassthroughSubject<QualityReading, Error>()
  private let summarySubject = CurrentValueSubject<SessionSummary?, Error>(nil)

  private let queue = DispatchQueue(label: "CameraHeartRate.HeartRateSession")
  private let lock = NSLock()
  private var started = false
  private var sourceSubscription: AnyCancellable?
  private var pipeline = Set<AnyCancellable>()

  // confined to `queue`
  private let frameSubject = PassthroughSubject<FrameInfo, Error>()
  private let droppedSubject = PassthroughSubject<DroppedFrameInfo, Error>()
  private var firstSeconds: Double?
  private var lastFrameMs: Double?
  private var finished = false
  private let marks = MarkLog()

  /// A session reading frames of any kind, reduced to colour statistics by `reduce` on the source's
  /// queue as each frame arrives. Frames `reduce` returns `nil` for count as dropped.
  public init<S: FrameSource>(source: S, options: Options = .init(), reduce: @escaping (S.Frame) -> ColorStat?) {
    self.framesPerSecond = source.framesPerSecond
    self.options = options
    self.events = source.frames()
      .map { event -> FrameEvent<ColorStat?> in
        switch event {
        case let .frame(frame, seconds): return .frame(reduce(frame), seconds: seconds)
        case let .dropped(seconds): return .dropped(seconds: seconds)
        }
      }
      .eraseToAnyPublisher()
  }

  /// A session reading pixel frames, reduced to colour statistics with `reducer`.
  public convenience init<S: FrameSource>(source: S, reducer: ColorStatReducer = .init(), options: Options = .init())
  where S.Frame: PixelFrame {
    self.init(source: source, options: options, reduce: { reducer.colorStat(of: $0) })
  }

  deinit {
    sourceSubscription?.cancel()
  }

  /// Starts the source and the pipeline. A session runs once.
  public func start() throws {
    lock.lock()
    defer { lock.unlock() }
    guard !started else { throw HeartRateSessionError.alreadyStarted }
    started = true
    buildPipeline()
    sourceSubscription = events
      .receive(on: queue)
      .sink(receiveCompletion: { [weak self] in self?.finish($0) },
            receiveValue: { [weak self] in self?.handle($0) })
  }

  /// Stops the source and ends the session, which then produces its summary. Does nothing if the
  /// session has not started or has already ended.
  public func stop() {
    lock.lock()
    defer { lock.unlock() }
    guard started else { return }
    queue.async {
      self.sourceSubscription?.cancel()
      self.finish(.finished)
    }
  }

  /// Marks a moment, such as the start of an exercise; the summary is split into segments at marks.
  /// - Parameter timeMs: when, in milliseconds since the first frame. Defaults to the latest frame received.
  public func mark(_ label: String, atTimeMs timeMs: Double? = nil) {
    queue.async {
      guard !self.finished else { return }
      self.marks.items.append(TimeMark(label: label, timeMs: timeMs ?? self.lastFrameMs ?? 0))
    }
  }

  // MARK: on `queue`

  private func handle(_ event: FrameEvent<ColorStat?>) {
    guard !finished else { return }
    let origin = firstSeconds ?? event.seconds
    firstSeconds = origin
    let ms = (event.seconds - origin) * 1000
    if case let .frame(stat?, _) = event {
      lastFrameMs = ms
      frameSubject.send(FrameInfo(colorStat: stat, timeMs: ms))
    } else {
      droppedSubject.send(DroppedFrameInfo(timeMs: ms))
    }
  }

  private func finish(_ completion: Subscribers.Completion<Error>) {
    guard !finished else { return }
    finished = true
    frameSubject.send(completion: completion)
    droppedSubject.send(completion: completion)
  }

  // MARK: pipeline

  private func buildPipeline() {
    let fps = framesPerSecond
    let options = self.options
    let channels = options.channels
    let samples = frameSubject
      .map { frame -> Sample in
        let rgb = frame.colorStat.mean
        let sum = channels.reduce(0.0) { sum, channel in
          switch channel {
          case .red: return sum + rgb.red
          case .green: return sum + rgb.green
          case .blue: return sum + rgb.blue
          }
        }
        return Sample(timeMs: frame.timeMs, value: sum / Double(channels.count))
      }
      .share()

    // real time
    let realTimeFPS = fps * Double(1 + options.realTimeInterpolation)
    let realTime = samples
      .interpolating(adding: options.realTimeInterpolation, interpolator: Sample.interpolator())
      .markPeaksAndTransform(minimumPeriod: Int(realTimeFPS * minimumHeartBeatDurationMs / 1000),
                             maximumPeriod: Int(realTimeFPS * maximumHeartBeatDurationMs / 1000),
                             strategy: .best(samplingHz: realTimeFPS))
      .share()
      .eraseToAnyPublisher()

    realTime
      .map { SignalPoint(timeMs: $0.timeMs, value: $0.value, isPeak: $0.isPeak, isInterpolated: $0.isInterpolated) }
      .subscribe(signalSubject)
      .store(in: &pipeline)

    var previousBeatMs: Double?
    realTime
      .filter(\.isPeak)
      .map { point -> Beat in
        defer { previousBeatMs = point.timeMs }
        return Beat(timeMs: point.timeMs, intervalMs: previousBeatMs.map { point.timeMs - $0 })
      }
      .subscribe(beatSubject)
      .store(in: &pipeline)

    realTimeQuality(signal: realTime, signalFPS: realTimeFPS,
                    frameInfo: frameSubject.eraseToAnyPublisher(), frameInfoFPS: fps)
      .map { QualityReading(quality: $0.1, suggestion: $0.0) }
      .subscribe(qualitySubject)
      .store(in: &pipeline)

    // summary, once the frames end
    let summarySubject = self.summarySubject
    let marks = self.marks
    samples.collect()
      .combineLatest(asRanges(droppedSubject, fps: fps).collect())
      .map { points, dropped in
        summarize(points, dropped: dropped, marks: marks.items, framesPerSecond: fps,
                  interpolator: Sample.interpolator(), adding: options.summaryInterpolation,
                  includeRawData: options.includeRawData)
      }
      .sink(receiveCompletion: { completion in
        if case .failure = completion { summarySubject.send(completion: completion) }
      }, receiveValue: { summarySubject.send($0) })
      .store(in: &pipeline)
  }
}

/// The session's marks, shared with the summary stage. Only touched on the session's queue.
private final class MarkLog {
  var items = [TimeMark]()
}

/// A point of the session's signal.
private struct Sample: SignalSample, PeakAware, InterpolationAware {
  let timeMs: Double
  let value: Double
  var isInterpolated = false
  var isPeak = false

  mutating func setPeak() { isPeak = true }

  static func interpolator() -> SampleInterpolator<Sample, CubicSplineInterpolator> {
    SampleInterpolator(interpolator: CubicSplineInterpolator(boundary: .natural),
                      create: { timeMs, value in Sample(timeMs: timeMs, value: value, isInterpolated: true) })
  }
}
