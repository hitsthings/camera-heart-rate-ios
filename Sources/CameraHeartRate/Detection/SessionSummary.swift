// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation

/// The analysis of a finished session: heart-rate statistics for each stretch between marks.
///
/// Encodes (with `JSONEncoder`) to the same JSON the summary has always had; `jsonObject()` gives that
/// JSON as Foundation objects, for code that still reads the summary as a dictionary.
public struct SessionSummary: Codable, Equatable {
  /// One stretch of the session, split at `HeartRateSession.mark(_:atTimeMs:)`.
  public struct Segment: Codable, Equatable {
    /// The mark the segment starts at, or `nil` for the first segment, which starts at the first frame.
    public let startMark: TimeMark?
    /// The mark the segment ends at, or `nil` for the last segment, which ends at the last frame.
    public let endMark: TimeMark?
    public let durationMs: Double
    public let stats: Stats

    public init(startMark: TimeMark?, endMark: TimeMark?, durationMs: Double, stats: Stats) {
      self.startMark = startMark
      self.endMark = endMark
      self.durationMs = durationMs
      self.stats = stats
    }

    private enum CodingKeys: String, CodingKey {
      case startMark = "start", endMark = "end", durationMs = "lengthMs", stats
    }

    public init(from decoder: Decoder) throws {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      startMark = try container.decodeIfPresent(TimeMark.self, forKey: .startMark)
      endMark = try container.decodeIfPresent(TimeMark.self, forKey: .endMark)
      durationMs = try container.decode(Double.self, forKey: .durationMs)
      stats = try container.decode(Stats.self, forKey: .stats)
    }

    // a segment without a mark has always written `null` rather than leaving the key out
    public func encode(to encoder: Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      try container.encode(startMark, forKey: .startMark)
      try container.encode(endMark, forKey: .endMark)
      try container.encode(durationMs, forKey: .durationMs)
      try container.encode(stats, forKey: .stats)
    }
  }

  /// Beat-to-beat (RR) interval statistics for a segment. With no usable intervals, the means, RMSSD
  /// and BPM are 0 rather than NaN.
  public struct Stats: Codable, Equatable {
    /// How many intervals the segment had, including any judged bad.
    public let intervalCount: Int
    /// The mean of the good intervals, in milliseconds.
    public let meanIntervalMs: Double
    /// The median, 10th and 90th percentile of the intervals in the plausible heart-rate range,
    /// before bad intervals are removed, in milliseconds.
    public let medianIntervalMs: Double
    public let p10IntervalMs: Double
    public let p90IntervalMs: Double
    /// 0 (unusable) to 1 (every interval good).
    public let quality: Double
    /// The root mean square of successive differences between good intervals, in milliseconds: a
    /// measure of heart-rate variability.
    public let rmssdMs: Double
    /// The mean heart rate, from `meanIntervalMs`.
    public let bpm: Double

    public init(intervalCount: Int, meanIntervalMs: Double, medianIntervalMs: Double,
                p10IntervalMs: Double, p90IntervalMs: Double, quality: Double, rmssdMs: Double, bpm: Double) {
      self.intervalCount = intervalCount
      self.meanIntervalMs = meanIntervalMs
      self.medianIntervalMs = medianIntervalMs
      self.p10IntervalMs = p10IntervalMs
      self.p90IntervalMs = p90IntervalMs
      self.quality = quality
      self.rmssdMs = rmssdMs
      self.bpm = bpm
    }

    private enum CodingKeys: String, CodingKey {
      case intervalCount = "count", meanIntervalMs = "mean", medianIntervalMs = "dirtyMedian",
           p10IntervalMs = "dirtyP10", p90IntervalMs = "dirtyP90", quality, rmssdMs = "rmssd", bpm
    }
  }

  /// One processed point of the signal, included when the session asks for raw data.
  public struct RawSample: Codable, Equatable {
    public let timeMs: Double
    public let value: Double
    public let isPeak: Bool
    /// Whether the point was interpolated between two frames rather than read from one.
    public let isInterpolated: Bool

    public init(timeMs: Double, value: Double, isPeak: Bool, isInterpolated: Bool) {
      self.timeMs = timeMs
      self.value = value
      self.isPeak = isPeak
      self.isInterpolated = isInterpolated
    }

    private enum CodingKeys: String, CodingKey {
      case timeMs = "ms", value = "signal", isPeak = "peak", isInterpolated = "interpolated"
    }
  }

  public let segments: [Segment]
  /// Every processed point, when requested (`includeRawData`); otherwise empty.
  public let rawData: [RawSample]
  public let droppedRanges: [DroppedFrameRange]

  public init(segments: [Segment], rawData: [RawSample], droppedRanges: [DroppedFrameRange]) {
    self.segments = segments
    self.rawData = rawData
    self.droppedRanges = droppedRanges
  }

  /// The summary's JSON as Foundation objects (dictionaries, arrays, numbers, strings and `NSNull`),
  /// ready for `JSONSerialization` or code that reads the summary by key.
  public func jsonObject() -> NSDictionary {
    func mark(_ mark: TimeMark?) -> Any {
      guard let mark = mark else { return NSNull() }
      return ["label": mark.label, "ms": mark.timeMs] as NSDictionary
    }
    return [
      "segments": segments.map { segment -> NSDictionary in
        let stats = segment.stats
        return [
          "start": mark(segment.startMark),
          "end": mark(segment.endMark),
          "lengthMs": segment.durationMs,
          "stats": [
            "count": stats.intervalCount,
            "mean": stats.meanIntervalMs,
            "dirtyMedian": stats.medianIntervalMs,
            "dirtyP10": stats.p10IntervalMs,
            "dirtyP90": stats.p90IntervalMs,
            "quality": stats.quality,
            "rmssd": stats.rmssdMs,
            "bpm": stats.bpm,
          ] as NSDictionary,
        ]
      },
      "rawData": rawData.map {
        ["ms": $0.timeMs, "signal": $0.value, "peak": $0.isPeak, "interpolated": $0.isInterpolated] as NSDictionary
      },
      "droppedRanges": droppedRanges.map {
        ["start": $0.startMs / 1000, "end": $0.endMs / 1000, "count": $0.count] as NSDictionary
      },
    ] as NSDictionary
  }
}

/// Summarizes a finished session: peaks, RR intervals and their statistics per `TimeMark` segment.
///
/// `interpolator` may be fresh or may already hold some or all of `points` (for example from a
/// real-time `interpolating` pipeline): every point is sent to it, and points it already has are ignored.
public func summarize<Sample: SignalSample & PeakAware & InterpolationAware, I: Interpolator>(
  _ points: [Sample], dropped: [DroppedFrameRange], marks: [TimeMark],
  framesPerSecond: Double,
  interpolator: SampleInterpolator<Sample, I>, adding: Int, includeRawData: Bool,
  strategy: (_ samplingHz: Double) -> PeakDetectionStrategy = PeakDetectionStrategy.best(samplingHz:)
) -> SessionSummary {
  NSLog("postProcessing started, length: \(points.count)")
  let effectiveFPS = framesPerSecond * Double(1 + adding)
  // effective frame per sec * minimum seconds per beat = minimm effective framews per beat
  let minIntervalFrames = Int(effectiveFPS * (minimumHeartBeatDurationMs / 1000.0))
  let maxIntervalFrames = Int(effectiveFPS * (maximumHeartBeatDurationMs / 1000.0))
  
  let realAndInterpolated : [Sample] = points.interpolate(adding: adding, interpolator: interpolator)
  NSLog("interpolating completed, length: \(realAndInterpolated.count)")
  let peaks : [DerivedSample<Sample>]
  let rawData : [SessionSummary.RawSample]
  
  
  let detectionStrategy = strategy(effectiveFPS)

  if includeRawData {
    NSLog("Including raw data")
    // to diagnose, we return all data (not just peaks) in simulator
    let tagged = realAndInterpolated.markPeaksAndTransform(minimumPeriod: minIntervalFrames, maximumPeriod: maxIntervalFrames, strategy: detectionStrategy)
    peaks = tagged.filter({ $0.isPeak })
    rawData = tagged.map({
      SessionSummary.RawSample(timeMs: $0.timeMs, value: $0.value, isPeak: $0.isPeak, isInterpolated: $0.isInterpolated)
    })
  } else {
    // not sure, but presumably better to filter out the non-peaks (filterPeaks) instead of returning
    // all points and then filtering down to peaks (markPeaks + filter).
    peaks = realAndInterpolated.filterPeaksAndTransform(minimumPeriod: minIntervalFrames, maximumPeriod: maxIntervalFrames, strategy: detectionStrategy)
    rawData = []
  }
  NSLog("peak tagging completed, length: \(peaks.count)")
  
  let segmented = segmentByTimeMarks(points: points, peaks: peaks, marks: marks)
  NSLog("segmenting completed, length: \(segmented.count)")
  let segments = segmented.map { segment in
    SessionSummary.Segment(startMark: segment.start, endMark: segment.end, durationMs: segment.durationMs,
                           stats: toStats(determineSegmentQuality(toIntervals(segment: segment))))
  }
  NSLog("interval processing completed")
  let summary = SessionSummary(segments: segments, rawData: rawData, droppedRanges: dropped)
  NSLog("postProcessing completed")
  NSLog("Dropped range count: \(dropped.count)")
  return summary
}


fileprivate func toStats(_ qualityInfo : QualityInfo) -> SessionSummary.Stats {
  let processedIntervals = qualityInfo.processedIntervals
  // no good intervals: report zeros rather than 0/0 = NaN, which is not valid JSON
  let noGoodIntervals = processedIntervals.isEmpty || qualityInfo.goodCount == 0
  let meanInterval = noGoodIntervals ? 0 : processedIntervals.reduce(0, { $0 + ($1 ?? 0) }) / Double(qualityInfo.goodCount)
  return SessionSummary.Stats(
    intervalCount: processedIntervals.count,
    meanIntervalMs: meanInterval,
    medianIntervalMs: qualityInfo.decentMedian,
    p10IntervalMs: qualityInfo.decentP10,
    p90IntervalMs: qualityInfo.decentP90,
    quality: qualityInfo.quality,
    rmssdMs: noGoodIntervals ? 0 : rootMeanSquared(successiveDifferences(processedIntervals)),
    bpm: noGoodIntervals ? 0 : (1000 * 60) / meanInterval
  )
}
