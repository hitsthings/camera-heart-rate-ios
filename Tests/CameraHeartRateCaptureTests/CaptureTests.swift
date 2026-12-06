// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest
import Combine
import AVFoundation
@testable import CameraHeartRateCapture

final class PixelBufferFrameTests: XCTestCase {

  private func pixelBuffer(width: Int, height: Int, format: OSType = kCVPixelFormatType_32BGRA,
                           fill: (Int, Int) -> (r: UInt8, g: UInt8, b: UInt8)) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let status = CVPixelBufferCreate(kCFAllocatorDefault, width, height, format, nil, &buffer)
    XCTAssertEqual(status, kCVReturnSuccess)
    let pb = try XCTUnwrap(buffer)
    if format == kCVPixelFormatType_32BGRA {
      CVPixelBufferLockBaseAddress(pb, [])
      let base = CVPixelBufferGetBaseAddress(pb)!.assumingMemoryBound(to: UInt8.self)
      let rowBytes = CVPixelBufferGetBytesPerRow(pb)
      for y in 0..<height {
        for x in 0..<width {
          let (r, g, b) = fill(x, y)
          let o = y * rowBytes + x * 4
          base[o] = b; base[o + 1] = g; base[o + 2] = r; base[o + 3] = 255
        }
      }
      CVPixelBufferUnlockBaseAddress(pb, [])
    }
    return pb
  }

  func testABGRAPixelBufferIsReadAsAFrame() throws {
    let pb = try pixelBuffer(width: 64, height: 48) { _, y in y < 24 ? (200, 40, 20) : (100, 40, 20) }
    XCTAssertEqual(pb.layout, .bgra8)
    XCTAssertGreaterThanOrEqual(pb.bytesPerRow, 64 * 4)
    let stat = try XCTUnwrap(ColorStatReducer().colorStat(of: pb))
    XCTAssertEqual(stat.rgb.red, 150.0 / 255, accuracy: 1e-9)
    XCTAssertEqual([stat.minR, stat.maxR, stat.minG, stat.maxG], [100, 200, 40, 40])
  }

  func testPlanarBuffersAreNotRead() throws {
    let pb = try pixelBuffer(width: 64, height: 48, format: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) { _, _ in (0, 0, 0) }
    XCTAssertNil(pb.layout)
    XCTAssertNil(ColorStatReducer().colorStat(of: pb))
  }
}

final class CameraFormatTests: XCTestCase {
  private func format(_ w: Int32, _ h: Int32, _ rates: ClosedRange<Double>...) -> CameraFormatCandidate {
    CameraFormatCandidate(width: w, height: h, frameRateRanges: rates)
  }

  func testTheSmallestFormatThatReachesTheFrameRateIsChosen() {
    let formats = [
      format(1920, 1080, 1...60),
      format(640, 480, 1...30),
      format(352, 288, 1...24),
      format(1280, 720, 1...30),
    ]
    XCTAssertEqual(bestFormatIndex(formats, framesPerSecond: 30), 1)
    XCTAssertEqual(bestFormatIndex(formats, framesPerSecond: 60), 0)
    XCTAssertEqual(bestFormatIndex(formats, framesPerSecond: 24), 2)
    XCTAssertNil(bestFormatIndex(formats, framesPerSecond: 120))
  }

  func testFrameRatesAreMatchedWithFloatingPointSlack() {
    // devices report 29.97-style rates as e.g. 30.000000001
    XCTAssertEqual(bestFormatIndex([format(640, 480, 2...29.999999)], framesPerSecond: 30), 0)
  }
}

final class VideoFileFrameSourceTests: XCTestCase {
  private static var videoURL: URL?

  /// A 15 s, 30 fps, 64 × 48 video whose red level pulses once a second.
  private func pulsingVideo() throws -> URL {
    if let url = Self.videoURL { return url }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("pulse-\(UUID().uuidString).mov")
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 48,
    ])
    input.expectsMediaDataInRealTime = false
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 48,
    ])
    writer.add(input)
    XCTAssertTrue(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    let fps = 30
    for i in 0..<(15 * fps) {
      while !input.isReadyForMoreMediaData { usleep(1000) }
      let t = Double(i) / Double(fps)
      // a sharp pulse at each whole second
      let phase = t - t.rounded(.down)
      let pulse = exp(-pow((min(phase, 1 - phase)) / 0.08, 2) / 2)
      let red = UInt8(140 + 80 * pulse)
      var pb: CVPixelBuffer?
      CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
      let buffer = try XCTUnwrap(pb)
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
      let rowBytes = CVPixelBufferGetBytesPerRow(buffer)
      for y in 0..<48 { for x in 0..<64 { let o = y * rowBytes + x * 4; base[o] = 20; base[o + 1] = 20; base[o + 2] = red; base[o + 3] = 255 } }
      CVPixelBufferUnlockBaseAddress(buffer, [])
      XCTAssertTrue(adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: CMTimeScale(fps))))
    }
    input.markAsFinished()
    let done = expectation(description: "written")
    writer.finishWriting { done.fulfill() }
    wait(for: [done], timeout: 30)
    XCTAssertEqual(writer.status, .completed, "\(String(describing: writer.error))")
    Self.videoURL = url
    return url
  }

  override class func tearDown() {
    if let url = videoURL { try? FileManager.default.removeItem(at: url) }
    super.tearDown()
  }

  func testEveryFrameIsReadInOrderAndTheStreamFinishes() throws {
    let source = try VideoFileFrameSource(url: pulsingVideo())
    XCTAssertEqual(source.framesPerSecond, 30, accuracy: 0.01)
    let result = try XCTUnwrap(source.frames().map(\.seconds).collectBlocking(timeout: .now() + 30))
    guard case .finished = result.1 else { return XCTFail("\(result.1)") }
    let times = try XCTUnwrap(result.0)
    XCTAssertEqual(times.count, 450)
    XCTAssertEqual(times.first, 0)
    XCTAssertEqual(try XCTUnwrap(times.last), 449.0 / 30, accuracy: 1e-6)
    XCTAssertEqual(times, times.sorted())
  }

  func testAVideoOfAPulseGivesItsHeartRate() throws {
    let session = try HeartRateSession.video(url: pulsingVideo())
    var summary: NSDictionary?
    let done = expectation(description: "summary")
    let c = session.summary.sink(receiveCompletion: { _ in }, receiveValue: { summary = $0; done.fulfill() })
    try session.start()
    wait(for: [done], timeout: 30)
    c.cancel()
    let stats = (summary?["segments"] as? [NSDictionary])?.first?["stats"] as? NSDictionary
    XCTAssertEqual(try XCTUnwrap(stats?["bpm"] as? Double), 60, accuracy: 2)
  }

  func testPacedPlaybackRunsAtTheVideosOwnSpeed() throws {
    let source = try VideoFileFrameSource(url: pulsingVideo(), paced: true)
    let start = Date()
    let firstSecond = try XCTUnwrap(source.frames().prefix(31).collectBlocking(timeout: .now() + 10)?.0)
    XCTAssertEqual(firstSecond.count, 31)
    XCTAssertGreaterThanOrEqual(Date().timeIntervalSince(start), 0.95, "31 frames at 30 fps span one second")
  }

  func testCancellingStopsReading() throws {
    let source = try VideoFileFrameSource(url: pulsingVideo(), paced: true)
    var count = 0
    let c = source.frames().sink(receiveCompletion: { _ in }, receiveValue: { _ in count += 1 })
    usleep(200_000)
    c.cancel()
    let atCancel = count
    usleep(300_000)
    XCTAssertLessThanOrEqual(count - atCancel, 1)
    XCTAssertLessThan(count, 20)
  }

  func testAFileWithoutVideoIsRejected() {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).mov")
    XCTAssertThrowsError(try VideoFileFrameSource(url: url)) {
      XCTAssertEqual($0 as? VideoFileError, .noVideoTrack)
    }
  }
}
