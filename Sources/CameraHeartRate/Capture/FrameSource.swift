// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine

/// Something a frame source reports: a frame, or a frame the capture pipeline had to drop.
public enum FrameEvent<Frame> {
  /// A frame captured at `seconds` on the source's clock (any origin: only differences matter).
  case frame(Frame, seconds: Double)
  /// A frame that was captured at `seconds` but could not be delivered.
  case dropped(seconds: Double)

  public var seconds: Double {
    switch self {
    case .frame(_, let seconds), .dropped(let seconds): return seconds
    }
  }
}

/// Anything that produces timed frames: a camera, a video file, a network stream, a test fixture.
///
/// Subscribing to `frames()` starts the source and cancelling stops it; the publisher finishes when
/// the source runs out (such as the end of a file) and fails if capture fails. Events may arrive on
/// any queue. A frame only needs to stay valid until the subscriber returns from receiving it, so a
/// camera can recycle its buffers.
public protocol FrameSource {
  associatedtype Frame
  /// The rate frames are produced at; peak detection and interpolation are tuned to it.
  var framesPerSecond: Double { get }
  func frames() -> AnyPublisher<FrameEvent<Frame>, Error>
}
