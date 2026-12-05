// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation

public func summarize<Point: Point2D & PeakAware & InterpolationAware, I: Interpolator>(
  _ points: [Point], dropped: [DroppedFrameRange], marks: [TimeMark],
  FPS: Double,
  interpolator: PointInterpolator<Point, I>, adding: Int, includeRawData: Bool,
  getStrategy: (Double) -> PeakDetectionStrategy = getBestStrategy(samplingHz:)
) -> NSDictionary {
  NSLog("postProcessing started, length: \(points.count)")
  let effectiveFPS = FPS * Double(1 + adding)
  // effective frame per sec * minimum seconds per beat = minimm effective framews per beat
  let minIntervalFrames = Int(effectiveFPS * (minimumHeartBeatDurationMs / 1000.0))
  let maxIntervalFrames = Int(effectiveFPS * (maximumHeartBeatDurationMs / 1000.0))
  
  let realAndInterpolated : [Point] = points.interpolate(adding: adding, prepopulatedInterpolator: interpolator)
  NSLog("interpolating completed, length: \(realAndInterpolated.count)")
  let peaks : [SourcedPoint2D<Point>]
  let rawData : [NSDictionary]
  
  
  let detectionStrategy = getStrategy(effectiveFPS)

  if includeRawData {
    NSLog("Including raw data")
    // to diagnose, we return all data (not just peaks) in simulator
    let tagged = realAndInterpolated.markPeaksAndTransform(minimumPeriod: minIntervalFrames, maximumPeriod: maxIntervalFrames, strategy: detectionStrategy)
    peaks = tagged.filter({ $0.isPeak })
    rawData = tagged.map({
      [
        "ms": $0.ms,
        "signal": $0.signal,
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
    (segment : MarkedSegment<SourcedPoint2D<Point>>) -> (MarkedSegment<SourcedPoint2D<Point>>, NSDictionary?) in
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
  if qualityInfo.processedIntervals.isEmpty {
    return [
      "count": 0,
      "mean": 0,
      "dirtyMedian": qualityInfo.decentMedian,
      "dirtyP10": qualityInfo.decentP10,
      "dirtyP90": qualityInfo.decentP90,
      "quality": qualityInfo.quality,
      "rmssd": 0,
      "bpm": 0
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
