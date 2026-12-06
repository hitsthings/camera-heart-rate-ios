// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine

public protocol Filter {
  func receive(_ input : Double) -> Double
}
extension Filter {
  public func receive(_ inputs : [Double]) -> [Double] {
    return inputs.map(receive(_:))
  }
  
  func apply<P : Publisher, Sample: SignalSample>(_ subject: P) -> AnyPublisher<P.Output, P.Failure>
  where P.Output : DerivedSample<Sample> {
    subject.filtered(by: self)
  }
}

extension Publisher {
  /// Runs each sample's value through `filter`, keeping its time and the sample it came from.
  /// The filter keeps state between samples, so give each pipeline its own filter.
  public func filtered<F: Filter, Source: SignalSample>(by filter: F) -> AnyPublisher<Output, Failure>
  where Output : DerivedSample<Source> {
    map { sample in sample.with(value: filter.receive(sample.value)) }
      .eraseToAnyPublisher()
  }
}


public class LeadingDCRemoval : Filter {
  var first : Double?
  public func receive(_ input: Double) -> Double {
    if first == nil {
      first = input
    }
    return input - first!
  }
}
