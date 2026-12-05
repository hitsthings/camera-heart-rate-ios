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
  
  public func apply<P : Publisher, Point: Point2D>(_ subject: P) -> AnyPublisher<P.Output, P.Failure>
  where P.Output : SourcedPoint2D<Point> {
    return subject.map { p in
      p.map(y: self.receive(p.y))
    }
    .eraseToAnyPublisher()
  }
}


public class LeadingDCRemoval : Filter {
  public var first : Double?
  public func receive(_ input: Double) -> Double {
    if first == nil {
      first = input
    }
    return input - first!
  }
}
