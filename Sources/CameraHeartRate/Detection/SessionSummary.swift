// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation

/// Summarizes a finished session: peaks, RR intervals and their statistics per `TimeMark` segment.
///
/// `interpolator` may be fresh or may already hold some or all of `points` (for example from a
/// real-time `interpolating` pipeline): every point is sent to it, and points it already has are ignored.
public func summarize<Sample: SignalSample & PeakAware & InterpolationAware, I: Interpolator>(
  _ points: [Sample], dropped: [DroppedFrameRange], marks: [TimeMark],
  FPS: Double,
  interpolator: SampleInterpolator<Sample, I>, adding: Int, includeRawData: Bool,
  getStrategy: (Double) -> PeakDetectionStrategy = getBestStrategy(samplingHz:)
) -> NSDictionary {
  NSLog("postProcessing started, length: \(points.count)")
  let effectiveFPS = FPS * Double(1 + adding)
  // effective frame per sec * minimum seconds per beat = minimm effective framews per beat
  let minIntervalFrames = Int(effectiveFPS * (minimumHeartBeatDurationMs / 1000.0))
  let maxIntervalFrames = Int(effectiveFPS * (maximumHeartBeatDurationMs / 1000.0))
  
  let realAndInterpolated : [Sample] = points.interpolate(adding: adding, interpolator: interpolator)
  NSLog("interpolating completed, length: \(realAndInterpolated.count)")
  let peaks : [DerivedSample<Sample>]
  let rawData : [NSDictionary]
  
  
  let detectionStrategy = getStrategy(effectiveFPS)

  if includeRawData {
    NSLog("Including raw data")
    // to diagnose, we return all data (not just peaks) in simulator
    let tagged = realAndInterpolated.markPeaksAndTransform(minimumPeriod: minIntervalFrames, maximumPeriod: maxIntervalFrames, strategy: detectionStrategy)
    peaks = tagged.filter({ $0.isPeak })
    rawData = tagged.map({
      [
        "ms": $0.timeMs,
        "signal": $0.value,
        "peak": $0.isPeak,
        "interpolated": $0.isInterpolated
      ]
    })
  } else {
    // not sure, but presumably better to filter out the non-peaks (filterPeaks) instead of returning
    // all points and then filtering down to peaks (markPeaks + filter).
    peaks = realAndInterpolated.filterPeaksAndTransform(minimumPeriod: minIntervalFrames, maximumPeriod: maxIntervalFrames, strategy: detectionStrategy)
    rawData = [NSDictionary]()
  }
  NSLog("peak tagging completed, length: \(peaks.count)")
  
  let segmented = segmentByTimeMarks(points: points, peaks: peaks, marks: marks)
  NSLog("segmenting completed, length: \(segmented.count)")
  let processedSegments = segmented.map({
    (segment : MarkedSegment<DerivedSample<Sample>>) -> (MarkedSegment<DerivedSample<Sample>>, NSDictionary?) in
    let intervals = toIntervals(segment: segment)
    let qualityInfo = determineSegmentQuality(intervals)
    let stats = toStats(qualityInfo)
    return (segment, stats)
  })
  NSLog("interval processing completed")
  let summary = [
    "segments": processedSegments.map({ (tuple) -> NSDictionary in
      let (segment, stats) = tuple
      return [
        "start": segment.start?.toDict() as Any,
        "end": segment.end?.toDict() as Any,
        "lengthMs": segment.durationMs,
        "stats": stats as Any
      ]
    }),
    "rawData": rawData,
    "droppedRanges": dropped.map({ $0.toDict() })
  ] as NSDictionary
  NSLog("postProcessing completed")
  NSLog("Dropped range count: \(dropped.count)")
  return summary
}


fileprivate func toStats(_ qualityInfo : QualityInfo) -> NSDictionary {
  // no good intervals: report zeros rather than 0/0 = NaN, which is not valid JSON
  if qualityInfo.processedIntervals.isEmpty || qualityInfo.goodCount == 0 {
    return [
      "count": qualityInfo.processedIntervals.count,
      "mean": 0.0,
      "dirtyMedian": qualityInfo.decentMedian,
      "dirtyP10": qualityInfo.decentP10,
      "dirtyP90": qualityInfo.decentP90,
      "quality": qualityInfo.quality,
      "rmssd": 0.0,
      "bpm": 0.0
    ]
  }
  let processedIntervals = qualityInfo.processedIntervals
  let avgInterval = processedIntervals.reduce(0, { $0 + ($1 ?? 0) }) / Double(qualityInfo.goodCount)
  return [
    "count": processedIntervals.count,
    "mean": avgInterval,
    "dirtyMedian": qualityInfo.decentMedian,
    "dirtyP10": qualityInfo.decentP10,
    "dirtyP90": qualityInfo.decentP90,
    "quality": qualityInfo.quality,
    "rmssd": rootMeanSquared(successiveDifferences(processedIntervals)),
    "bpm": (1000 * 60) / avgInterval
  ]
}
