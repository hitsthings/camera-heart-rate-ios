// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine

/// What the user could change about how their finger covers the camera to get a cleaner signal.
public enum PlacementSuggestion : String, CaseIterable, CustomDebugStringConvertible {
  /// The placement is fine.
  case none
  /// Part of the lens is uncovered: cover the whole lens and the torch.
  case coverWholeLens
  /// Pressing so hard that blood is squeezed out of the fingertip.
  case pressLighter
  /// Too light, or not quite over the lens: the torch shines straight through.
  case pressHarder

  public var debugDescription: String { rawValue }
}

extension Publisher where Output : PeakAwareSample {
  /// Rolling signal quality (0–1) every 2 s of this peak-marked signal, paired with the most common
  /// finger-placement suggestion of the latest second of `frames`.
  ///
  /// Values are delivered on whatever queue the inputs are; use `receive(on:)` to move them (for
  /// example to the main queue for UI). Each subscription keeps its own statistics.
  /// - Parameters:
  ///   - samplesPerSecond: the signal's rate, including any interpolated samples.
  ///   - frames: the frames the signal was read from, for the placement suggestion.
  ///   - framesPerSecond: the frames' rate.
  public func realTimeQuality<Frames: Publisher>(samplesPerSecond: Double, frames: Frames,
                                                 framesPerSecond: Double) -> AnyPublisher<QualityReading, Failure>
  where Frames.Output == FrameInfo, Frames.Failure == Failure {
    let signal = self
    let signalFPS = samplesPerSecond, frameInfo = frames, frameInfoFPS = framesPerSecond
    return Deferred { () -> AnyPublisher<QualityReading, Failure> in
      let runningStats = RunningIntervalStats(
        min: Int(minimumHeartBeatDurationMs),
        max: Int(maximumHeartBeatDurationMs),
        // 33ms error margin seems fine - less than one frame.
        // With 2307ms max and 272ms min, we get 62 buckets, so we'll get within ~2% of the actual percentile
        errorMargin: 33
      )

      let chunkSize = Swift.max(1, Int(2 * signalFPS)) // collect chunks of 2s so that we can make a new reading every 2s
      let chunksToProcess = 3 // calculate quality across last 3 chunks (aka 6s) for more reliability
      let intervalSegments : AnyPublisher<SegmentIntervals, Failure> = signal
        .collect(chunkSize)
        .compactMap({ chunk in
          // ignore the last chunk since we don't need real-time info at the end of the stream.
          if chunk.count < chunkSize { return nil }
          guard let segment = toSegment(points:chunk) else { return nil }
          let intervalSegment = toIntervals(segment: toPeaks(segment: segment))
          runningStats.send(intervalSegment)
          return intervalSegment
        })
        .eraseToAnyPublisher()
      let qualityWindows : AnyPublisher<Double, Failure> =
        windowing(publisher:intervalSegments, size:chunksToProcess)
        .compactMap {
          guard let stats = runningStats.getStats() else {
            // no peaks were in the sane range :(
            return nil
          }
          guard let segment = $0.join() else { return nil }
          return determineSegmentQuality(segment, median: stats.median, p10: stats.p10, p90: stats.p90).quality
        }
        .eraseToAnyPublisher()

      let suggestionChunkSize = Swift.max(1, Int(frameInfoFPS)) // new reading every second
      let suggestions = frameInfo
        .map({ placementSuggestion(for: $0.colorStat) })
        .collect(suggestionChunkSize)
        .compactMap({ frameSuggestions -> PlacementSuggestion? in
          if frameSuggestions.count < suggestionChunkSize { // don't process last one
            return nil
          }
          return mostCommonSuggestion(frameSuggestions)
        })
        .eraseToAnyPublisher()

      return suggestions.combineLatest(qualityWindows)
        .map { QualityReading(quality: $1, suggestion: $0) }
        .eraseToAnyPublisher()
    }
    .eraseToAnyPublisher()
  }
}

/// Ties go to the earlier suggestion in this list, so an evenly split second gives no hint.
fileprivate let suggestionPriority : [PlacementSuggestion] = [.none, .coverWholeLens, .pressLighter, .pressHarder]

/// The most frequent suggestion; ties are broken by `suggestionPriority`.
func mostCommonSuggestion(_ suggestions: [PlacementSuggestion]) -> PlacementSuggestion? {
  if suggestions.isEmpty { return nil }
  var counts : [PlacementSuggestion:Int] = [:]
  for suggestion in suggestions {
    counts[suggestion, default: 0] += 1
  }
  // `max(by:)` keeps the first of equal elements, so priority order breaks ties
  return suggestionPriority.max(by: { counts[$0, default: 0] < counts[$1, default: 0] })
}

/// `ColorStat.mean` channels are 0.0–1.0 averages; the ranges are raw 0–255 pixel values.
fileprivate let whiteishThreshold = 150.0 / 255.0
fileprivate let significantRedThreshold = 200.0 / 255.0
fileprivate let noRedMaxPixel: UInt8 = 200

/// Suggests how the user should adjust their finger, based on a single frame's colour statistics.
func placementSuggestion(for colorStat: ColorStat) -> PlacementSuggestion {
  // Widened to Int: an inverted range (min > max, e.g. stats over an empty region) counts as 0
  // instead of trapping on UInt8 underflow.
  func spread(_ range: ClosedRange<UInt8>) -> Int { Int(range.upperBound) - Int(range.lowerBound) }
  let brightnessRange = spread(colorStat.brightness)
  // at least two colors have larger variance than brightness does
  let highVarianceHue = (
    (spread(colorStat.red) > brightnessRange ? 1 : 0) +
    (spread(colorStat.green) > brightnessRange ? 1 : 0) +
    (spread(colorStat.blue) > brightnessRange ? 1 : 0)
  ) >= 2

  // all colors nearish to white (allowing for non-white areas around the edges)
  let whiteish = colorStat.mean.red > whiteishThreshold
    && colorStat.mean.blue > whiteishThreshold
    && colorStat.mean.green > whiteishThreshold

  if whiteish && !highVarianceHue { // direct flash showing often when finger is a bit too far from camera
    return .pressHarder
  }

  let significantRed = colorStat.mean.red > significantRedThreshold
  let noRed = colorStat.red.upperBound < noRedMaxPixel
  let significantNonRed = max(colorStat.mean.blue, colorStat.mean.green) > colorStat.mean.red / 3

  return highVarianceHue // multiple colors showing in the frame
    ? significantNonRed
      ? .coverWholeLens // it's probably at least partially uncovered since a covered frame would be mostly uniform
      : .pressHarder // else likely to be dark edges of the frame
    // else it's probably covered, just badly
    : significantRed && significantNonRed
      // red enough, but also other colors strong. Likely pressing too hard which creates a yellow/white circle in the red
      ? .pressLighter
      // if it's not at all red (no pixel reaches 200/255)
      // something else is maybe showing through.
      // TODO - possible we have an exposure issue and need to recalibrate
      : noRed ? .coverWholeLens : .none
}

struct QualityInfo {
  let processedIntervals: [Double?]
  let quality: Double
  let count: Int
  let goodCount : Int
  let badCount : Int
  let missingCount : Int
  let decentMedian: Double
  let decentP10: Double
  let decentP90: Double
}
fileprivate let NO_DATA_QUALITY = QualityInfo(
  processedIntervals: [],
  quality: 0,
  count: 0,
  goodCount: 0,
  badCount: 0,
  missingCount: 0,
  decentMedian: 0,
  decentP10: 0,
  decentP90: 0
)

func determineSegmentQuality(_ segment : SegmentIntervals?) -> QualityInfo {
  if segment == nil {
    return NO_DATA_QUALITY
  }
  guard let (median, p10, p90) = getDecentStats(segment!) else {
    return NO_DATA_QUALITY
  }
  
  return determineSegmentQuality(segment!, median: median, p10: p10, p90: p90)
}

fileprivate func isDecentInterval(_ interval: Double) -> Bool {
  return interval > minimumHeartBeatDurationMs && interval < maximumHeartBeatDurationMs
}

func getDecentStats(_ segment : SegmentIntervals) -> (median: Double, p10: Double, p90: Double)? {
  let intervals = segment.intervals
  if intervals.isEmpty {
    NSLog("No intervals")
    return nil
  }
  
  // we can only use this to calculate stats - filtering changes adjacent intervals.
  let decentIntervals = intervals.filter(isDecentInterval(_:)).sorted()
  if decentIntervals.isEmpty {
    NSLog("No DECENT intervals")
    return nil
  }
  
  let count = Double(decentIntervals.count)
  let median = decentIntervals[Int(floor(count/2))]
  let p10 = decentIntervals[Int(floor(count*1/10))]
  let p90 = decentIntervals[Int(floor(count*9/10))]
  return (median:median, p10:p10, p90:p90)
}

func determineSegmentQuality(_ segment : SegmentIntervals, median: Double, p10: Double, p90: Double) -> QualityInfo {
  let intervals = segment.intervals
  let maxMedianMultiple = min(2 * median, maximumHeartBeatDurationMs)
  let minMedianMultiple = max(median / 2, minimumHeartBeatDurationMs)
  // if one is 1/10th larger than median and the next is 1/10th smaller, consider it bad.
  // rationale: if they're both near the median, they're probably fine.
  let medianDiffSoftLimitMs : Double = median / 10
  // and one is this much smaller than p10 and next is this much bigger than p90
  // rationale: if p10 is very far from p90, it means there is a lot of variance. In that case, we don't want to lose peaks
  // that are real and just at the edge of the range.
  let p10DiffSoftLimitMs = (p90 - p10) / 10
  
  let smallSideLimit = min(median - medianDiffSoftLimitMs, p10 - p10DiffSoftLimitMs)
  let bigSideLimit = max(median + medianDiffSoftLimitMs, p90 + p10DiffSoftLimitMs)
  
  #if DEBUG
  NSLog("\n" +
    "median: \(median); p10: \(p10); p90: \(p90)\n" +
    "maxMedianMultiple: \(maxMedianMultiple); minMedianMultiple: \(minMedianMultiple)\n" +
    "smallSideLimit: \(smallSideLimit); bigSideLimit: \(bigSideLimit)"
  )
  #endif
  
  /*
   Some cases:
   - fast heart rate. No change. (quick, quick, quick) = GOOD = (0, 0, 0)
   - slow heart rate. No change. (slow, slow, slow) = GOOD = (0, 0, 0)
   - slow heart rate. Increasing for real (slow, mid, quick) = GOOD = (0, 1, 2)
   - fast heart rate. Dropped for real (quick, slow, slow) = GOOD = (0, -1, -1)
   - slow heart rate. We get a bad beat (slow, quick, quick) = BAD = (0, 1, 1)
   - fast heart rate. We get a bad beat (quick, quicker, quick) = BAD = (0, 1, 0)
   - fast heart rate. We miss a peak (quick, slow, quick) = BAD = (0, -1, 0)
   - slow heart rate. we miss a beat (slow, slower, slow) = BAD = (0, -1, 0)
   **/
  
  var goodCount = 0
  var prevGoodValue = intervals.first(where: isDecentInterval(_:))
  let processedIntervals = intervals.enumerated().dropFirst().dropLast()
    .map { i, interval -> Double? in
      let prev = intervals[i-1]
      let next = intervals[i+1]
      
      let maxBPMIncreasePerBeat = 20.0
      /*
        If we wanted to ensure BPM goes up by less than 15 per beat
        Ia = 1/A
        Ib = 1/B
        B - A < 15
       
        1/Ib - 1/Ia < 15
        1/Ib < 15 + 1/Ia
        1/(15 + 1/Ia) < Ib
      */
      
      let isGood =
        interval < maxMedianMultiple &&
        interval > minMedianMultiple &&
        !(
          (interval < smallSideLimit && next > bigSideLimit) || // more likely to be real - slowdown can happen in a beat
          
          //(interval > bigSideLimit   && next < smallSideLimit) // more likely for NEXT to be wrong - hard to speed up fast. So changed to...
          (prev > bigSideLimit   && interval < smallSideLimit)
        )
        &&
        ( // it is not a blip of increased BPM. (extra peak)
          // we expect this to come in pairs, roughly, so we need a reference to compare against that isn't the previous intterval
          // (which could also be bad). If we have two bads in a row, we reset the prevGoodValue and hope for the best.
          prevGoodValue == nil ||
          interval >= 1/(maxBPMIncreasePerBeat/60000 + 1/prevGoodValue!)
        ) &&
        ( // it is not a blip of decreased BPM. (skipped peak)
          // we don't expect this to come in pairs. We must consider that the prev might be an extra peak, so we only count it as skipped
          // if the average of prev and next intervals is faster.
          prev + next >= 2/(maxBPMIncreasePerBeat/60000 + 1/interval)
        )
      
      #if DEBUG
      if !isGood {
        let reason : String
        if interval >= maxMedianMultiple {
          reason = ">= maxMedianMultiple"
        } else if interval <= minMedianMultiple {
          reason = "<= minMedianMultiple"
        } else if (
          interval < smallSideLimit &&
          next > bigSideLimit
        ) {
          reason = "< soft limit"
        } else if (
//          interval > bigSideLimit &&
//          next < smallSideLimit
            prev > bigSideLimit   &&
            interval < smallSideLimit
        ) {
          reason = "> soft limit"
        } else if !(
          prevGoodValue == nil ||
          interval >= 1/(maxBPMIncreasePerBeat/60000 + 1/prevGoodValue!)
        ) {
          reason = "bpm increase throttled"
        } else {
          reason = "bpm decrease throttled"
        }
        NSLog(String(format: "bad:  %.0f reason: \(reason)", interval))
      } else {
        NSLog(String(format: "good: %.0f", interval))
      }
      #endif
      if isGood {
        goodCount += 1
        prevGoodValue = interval
        return interval
      }
      // if we have two bad ones in a row, lose the prevGoodValue
      if prev != prevGoodValue {
        prevGoodValue = nil
      }
      return nil
    }
  
  let totalCount = intervals.count
  let processedCount = processedIntervals.count
  let badCount = processedCount - goodCount
  let missingCount : Int = max(0, Int(segment.durationMs / 2000.0) - totalCount) // expect at least 30bpm aka 0.5bps, including unprocessed ones
  let quality = max(0.0, 1.0 - (Double(badCount + missingCount) / Double(processedCount)))
  #if DEBUG
    NSLog("badCount: \(badCount), missingCount: \(missingCount), goodCount: \(goodCount)")
  #endif
  return QualityInfo(
    processedIntervals: processedIntervals,
    quality: quality,
    count: totalCount,
    goodCount: goodCount,
    badCount: badCount,
    missingCount: missingCount,
    decentMedian: median,
    decentP10: p10,
    decentP90: p90
  )
  
}

/// A run of frames the source dropped, close enough together to report as one stretch.
public struct DroppedFrameRange: Codable, Equatable {
  /// When the first dropped frame was due, in milliseconds since the session's first frame.
  public let startMs : Double
  /// When the last dropped frame's slot ended (one frame after it was due), in milliseconds since the session's first frame.
  public let endMs : Double
  public var durationMs : Double { get { endMs - startMs } }
  /// How many frames were dropped.
  public let count : Int
  public init(startMs: Double, endMs: Double, count: Int) {
    self.startMs = startMs
    self.endMs = endMs
    self.count = count
  }

  // The summary's JSON reports `start` and `end` in seconds, as it always has.
  private enum CodingKeys: String, CodingKey {
    case startSeconds = "start", endSeconds = "end", count
  }

  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    self.init(startMs: try container.decode(Double.self, forKey: .startSeconds) * 1000,
              endMs: try container.decode(Double.self, forKey: .endSeconds) * 1000,
              count: try container.decode(Int.self, forKey: .count))
  }

  public func encode(to encoder: Encoder) throws {
    var container = encoder.container(keyedBy: CodingKeys.self)
    try container.encode(startMs / 1000, forKey: .startSeconds)
    try container.encode(endMs / 1000, forKey: .endSeconds)
    try container.encode(count, forKey: .count)
  }
}

fileprivate let CUTOFF_MS = 1000.0

extension Publisher where Output == DroppedFrameInfo {
  /// Groups dropped frames less than a second apart into ranges, each lasting until one frame after
  /// its last dropped frame. Each subscription keeps its own state.
  public func droppedFrameRanges(framesPerSecond fps: Double) -> AnyPublisher<DroppedFrameRange, Failure> {
    let frames = self
    return Deferred { () -> BatchingPublisher<DroppedFrameInfo, Failure> in
      var lastDroppedMs : Double = 0
      return frames.collect(until: {
        let diff = $0.timeMs - lastDroppedMs
        lastDroppedMs = $0.timeMs
        return diff > CUTOFF_MS
      })
    }
      .compactMap({ (batch : [DroppedFrameInfo]) -> DroppedFrameRange? in
        if batch.isEmpty {
          return nil
        }
        // A dropped frame occupies a whole frame slot, so the range ends one frame duration
        // (1000/fps ms) after the last dropped frame.
        let frameDurationMs = 1000 / fps
        return DroppedFrameRange(startMs: batch.first!.timeMs, endMs: batch.last!.timeMs + frameDurationMs,
                                 count: batch.count)
      })
      .eraseToAnyPublisher()
  }
}
