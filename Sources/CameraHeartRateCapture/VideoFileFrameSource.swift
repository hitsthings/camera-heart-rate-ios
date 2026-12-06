// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine
import AVFoundation

public enum VideoFileError: Error, Equatable {
  /// The file could not be opened or has no video track.
  case noVideoTrack
  /// Decoding failed part way through.
  case cannotRead(String)
}

/// Frames decoded from a video file, such as a recording of a fingertip over the camera.
///
/// By default frames are read as fast as they are asked for, which suits analysing recordings.
/// With `paced`, frames are released at the video's own speed, which mimics a live camera (useful in
/// the simulator, which has no camera). Each subscription reads the file from the start.
public struct VideoFileFrameSource: FrameSource {
  public typealias Frame = CVPixelBuffer

  public let url: URL
  public let framesPerSecond: Double
  public var paced: Bool

  private let asset: AVAsset
  private let track: AVAssetTrack

  public init(url: URL, paced: Bool = false) throws {
    let asset = AVURLAsset(url: url)
    guard let track = asset.tracks(withMediaType: .video).first else { throw VideoFileError.noVideoTrack }
    self.url = url
    self.asset = asset
    self.track = track
    self.paced = paced
    let rate = Double(track.nominalFrameRate)
    self.framesPerSecond = rate > 0 ? rate : 30
  }

  public func frames() -> AnyPublisher<FrameEvent<CVPixelBuffer>, Error> {
    let asset = self.asset, track = self.track, paced = self.paced
    return PullPublisher<FrameEvent<CVPixelBuffer>>(label: "CameraHeartRate.VideoFileFrameSource") {
      let reader: AVAssetReader
      do {
        reader = try AVAssetReader(asset: asset)
      } catch {
        throw VideoFileError.cannotRead(error.localizedDescription)
      }
      let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      ])
      output.alwaysCopiesSampleData = false
      reader.add(output)
      guard reader.startReading() else {
        throw VideoFileError.cannotRead(reader.error?.localizedDescription ?? "could not start reading")
      }

      var clock: (wall: DispatchTime, video: Double)?
      let next = { () -> Result<FrameEvent<CVPixelBuffer>, Error>? in
        while true {
          guard let sample = output.copyNextSampleBuffer() else {
            if reader.status == .failed {
              return .failure(VideoFileError.cannotRead(reader.error?.localizedDescription ?? "unknown error"))
            }
            return nil
          }
          // samples without an image (such as end-of-stream markers) carry no frame
          guard let image = CMSampleBufferGetImageBuffer(sample) else { continue }
          let seconds = CMSampleBufferGetOutputPresentationTimeStamp(sample).seconds
          if paced {
            let origin = clock ?? (DispatchTime.now(), seconds)
            clock = origin
            let due = origin.wall + (seconds - origin.video)
            let now = DispatchTime.now()
            if due > now { usleep(useconds_t((due.uptimeNanoseconds - now.uptimeNanoseconds) / 1000)) }
          }
          return .success(.frame(image, seconds: seconds))
        }
      }
      return (next: next, onCancel: { reader.cancelReading() })
    }
    .eraseToAnyPublisher()
  }
}

extension HeartRateSession {
  /// A session over a video file. See `VideoFileFrameSource`.
  public static func video(url: URL, paced: Bool = false, reducer: ColorStatReducer = .init(),
                           options: Options = .init()) throws -> HeartRateSession {
    HeartRateSession(source: try VideoFileFrameSource(url: url, paced: paced), reducer: reducer, options: options)
  }
}
