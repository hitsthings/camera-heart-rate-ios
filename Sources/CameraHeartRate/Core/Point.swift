// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed


import Foundation

/// One value of a signal at a moment in time: the unit every stage of the pipeline works on.
public protocol SignalSample {
  /// When the value was measured, in milliseconds since the session's first frame.
  var timeMs : Double { get }
  /// The signal's value at `timeMs`.
  var value : Double { get }
}

extension Sequence where Element : SignalSample {
  /// The samples' times and values as two parallel arrays.
  public func timesAndValues() -> (timesMs: [Double], values: [Double]) {
    var timesMs = [Double]()
    var values = [Double]()
    timesMs.reserveCapacity(underestimatedCount)
    values.reserveCapacity(underestimatedCount)
    for sample in self {
      timesMs.append(sample.timeMs)
      values.append(sample.value)
    }
    return (timesMs: timesMs, values: values)
  }
}

/// A sample computed from another one, such as a smoothed or filtered value, that keeps the sample it
/// came from in `source`.
public class DerivedSample<Source : SignalSample> : SignalSample {

  public let timeMs: Double
  public let value: Double
  internal var _source: Source
  /// The original sample this one was derived from.
  public var source: Source { get { _source } }

  public required init(source: Source) {
    self._source = source
    self.timeMs = source.timeMs
    self.value = source.value
  }

  public required init(original: DerivedSample<Source>, timeMs: Double, value: Double) {
    self._source = original.source
    self.timeMs = timeMs
    self.value = value
  }

  /// A copy with a new time or value, keeping the same source.
  public func with(timeMs: Double? = nil, value: Double? = nil) -> Self {
    return Self(original: self, timeMs: timeMs ?? self.timeMs, value: value ?? self.value)
  }
}
