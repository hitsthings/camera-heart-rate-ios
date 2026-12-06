// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation

func interval<Sample: SignalSample>(_ peakA : Sample, _ peakB : Sample) -> Double {
  return peakB.timeMs - peakA.timeMs
}
func interval(_ peakAMs : Double, _ peakBMs : Double) -> Double {
  return peakBMs - peakAMs
}
func intervals<S : Sequence>(_ seqA : S) -> [Double] where S.Element == Double {
  return zip(seqA, seqA.dropFirst()).map({ interval($0, $1) })
}
func intervals<S : Sequence>(_ seqA : S) -> [Double] where S.Element : SignalSample {
  return zip(seqA, seqA.dropFirst()).map({ interval($0, $1) })
}



struct SegmentIntervals : SignalSegment {
  var startMs: Double
  var endMs: Double
  let firstPeakMs : Double?
  let lastPeakMs : Double?
  var intervals : [Double]
  
  var hasPeaks : Bool { get { firstPeakMs != nil } }
  
  init(startMs: Double, endMs: Double, firstPeakMs: Double?, lastPeakMs: Double?, _ intervals:[Double]) {
    self.startMs = startMs
    self.endMs = endMs
    self.intervals = intervals
    self.firstPeakMs = firstPeakMs
    self.lastPeakMs = lastPeakMs
  }
  
  func jointInterval(next: Self) -> Double? {
    if !next.hasPeaks || !self.hasPeaks {
      return nil
    }
    return interval(self.lastPeakMs!, next.firstPeakMs!)
  }
  
  static func concat(_ items: [Self]) -> Self? {
    guard let start = items.first else { return nil }
    guard let end = items.last else { return nil }
    
    let peakedItems = items.filter({ $0.hasPeaks })
    guard let firstPeaked = peakedItems.first else {
      return Self(startMs: start.startMs, endMs: end.endMs, firstPeakMs: nil, lastPeakMs: nil, [])
    }
    var elements = [Double](firstPeaked.intervals)
    var prevPeaked = firstPeaked
    for segment in peakedItems.dropFirst() {
      elements.append(contentsOf: [prevPeaked.jointInterval(next: segment)!] + segment.intervals)
      prevPeaked = segment
    }
    return Self(
      startMs: start.startMs, endMs: end.endMs,
      firstPeakMs: firstPeaked.firstPeakMs, lastPeakMs: prevPeaked.lastPeakMs,
      elements
    )
  }
}

func toIntervals<T : PeakedSegment>(segment: T) -> SegmentIntervals {
  return SegmentIntervals(
    startMs:segment.startMs, endMs: segment.endMs,
    firstPeakMs: segment.peaks.first?.timeMs, lastPeakMs: segment.peaks.last?.timeMs,
    intervals(segment.peaks)
  )
}

class RunningIntervalStats {
  let runningStats : RunningApproximatePercentiles
  var lastSegment : SegmentIntervals?
  
  init(min: Int, max: Int, errorMargin: Int) {
    self.runningStats = RunningApproximatePercentiles(min: min, max: max, errorMargin: errorMargin)
  }
  
  func send(_ segment : SegmentIntervals) {
    if segment.hasPeaks {
      if let last = lastSegment {
        runningStats.send(last.jointInterval(next: segment)!)
      }
      lastSegment = segment
      runningStats.send(segment.intervals)
    }
  }
  
  func getStats() -> RunningApproximatePercentiles.Stats? {
    return runningStats.getStats()
  }
}
