// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

let usage = """
  usage: signal-animation <video> <output.gif|output.mp4|output.png> [options]

  Runs a fingertip recording through HeartRateSession and renders what it found: the raw per-frame
  signal, the filtered signal with each detected beat, the rolling quality score, the heart rate, and
  the session summary (BPM and HRV) at the end. Needs ffmpeg on the PATH to encode.

  options:
    --width <px>             output width; height is 9/16 of it (default 800)
    --fps <n>                output frame rate (default 20)
    --speed <x>              playback speed; 2 plays the recording twice as fast (default 1)
    --window <s>             seconds of signal on screen at once (default 8)
    --summary-seconds <s>    how long the summary stays on screen at the end (default 4)
    --at <s|end>             for a .png: the moment to draw, in seconds, or `end` for the summary
  """

struct Options {
  var video: URL
  var output: URL
  var width = 800
  var fps = 20.0
  var speed = 1.0
  var window = 8.0
  var summarySeconds = 4.0
  /// For a still: the moment to draw in milliseconds, or nil for the end, with the summary.
  var stillAtMs: Double?
  var isStill: Bool { output.pathExtension.lowercased() == "png" }

  init(_ arguments: [String]) throws {
    var positional = [String]()
    var args = arguments[...]
    func value(_ name: String) throws -> Double {
      guard let text = args.popFirst(), let number = Double(text), number > 0 else {
        throw UsageError("\(name) needs a positive number")
      }
      return number
    }
    var width = 800.0, fps = 20.0, speed = 1.0, window = 8.0, summary = 4.0
    while let arg = args.popFirst() {
      switch arg {
      case "--width": width = try value(arg)
      case "--fps": fps = try value(arg)
      case "--speed": speed = try value(arg)
      case "--window": window = try value(arg)
      case "--summary-seconds": summary = try value(arg)
      case "--at":
        if args.first == "end" { args.removeFirst(); stillAtMs = nil } else { stillAtMs = try value(arg) * 1000 }
      case "-h", "--help": throw UsageError(nil)
      default:
        if arg.hasPrefix("--") { throw UsageError("unknown option \(arg)") }
        positional.append(arg)
      }
    }
    guard positional.count == 2 else { throw UsageError("expected a video and an output file") }
    video = URL(fileURLWithPath: positional[0])
    output = URL(fileURLWithPath: positional[1])
    guard ["gif", "mp4", "mov", "png"].contains(output.pathExtension.lowercased()) else {
      throw UsageError("the output must be a .gif, .mp4, .mov or .png")
    }
    self.width = Int(width) / 2 * 2  // even, for video encoders
    self.fps = fps
    self.speed = speed
    self.window = window
    self.summarySeconds = summary
  }
}

struct UsageError: Error {
  let message: String?
  init(_ message: String?) { self.message = message }
}

/// Pipes raw BGRA frames into ffmpeg.
final class Encoder {
  private let process = Process()
  private let input = Pipe()

  init(output: URL, width: Int, height: Int, fps: Double) throws {
    var args = ["ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
                "-f", "rawvideo", "-pix_fmt", "bgra", "-s", "\(width)x\(height)", "-r", "\(fps)", "-i", "-"]
    if output.pathExtension.lowercased() == "gif" {
      // one palette for the whole animation, tuned to what changes between frames
      args += ["-vf", "split[a][b];[a]palettegen=stats_mode=diff[p];[b][p]paletteuse=dither=none:diff_mode=rectangle",
               "-loop", "0"]
    } else {
      args += ["-c:v", "libx264", "-pix_fmt", "yuv420p", "-crf", "20", "-movflags", "+faststart"]
    }
    args.append(output.path)
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = args
    process.standardInput = input
    try process.run()
  }

  func write(_ data: Data) { input.fileHandleForWriting.write(data) }

  func finish() throws {
    try input.fileHandleForWriting.close()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
      throw UsageError("ffmpeg failed with status \(process.terminationStatus)")
    }
  }
}

func run(_ options: Options) throws {
  FileHandle.standardError.write("Analysing \(options.video.lastPathComponent)…\n".data(using: .utf8)!)
  let recording = try record(video: options.video)
  let found = recording.summary?.segments.first.map { String(format: "%.0f bpm, RMSSD %.0f ms", $0.stats.bpm, $0.stats.rmssdMs) }
  FileHandle.standardError.write("""
    \(recording.raw.count) frames, \(recording.beats.count) beats, \(recording.quality.count) quality readings; \
    \(found ?? "no summary")\n
    """.data(using: .utf8)!)

  let width = options.width
  let height = width * 9 / 16 / 2 * 2
  let scale = CGFloat(width) / Renderer.canvas.width
  var renderer = Renderer(recording: recording)
  renderer.windowSeconds = options.window

  let bytesPerRow = width * 4
  let space = CGColorSpace(name: CGColorSpace.sRGB)!
  let bitmapInfo = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
  guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: bytesPerRow,
                            space: space, bitmapInfo: bitmapInfo) else { throw UsageError("cannot draw") }
  // a top-left origin in the 800 × 450 canvas
  ctx.translateBy(x: 0, y: CGFloat(height))
  ctx.scaleBy(x: scale, y: -scale)

  if options.isStill {
    let timeMs = Swift.min(options.stillAtMs ?? recording.durationMs, recording.durationMs)
    renderer.draw(in: ctx, timeMs: timeMs, summary: options.stillAtMs == nil ? 1 : 0)
    guard let image = ctx.makeImage(),
          let file = CGImageDestinationCreateWithURL(options.output as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { throw UsageError("cannot write \(options.output.path)") }
    CGImageDestinationAddImage(file, image, nil)
    guard CGImageDestinationFinalize(file) else { throw UsageError("cannot write \(options.output.path)") }
    FileHandle.standardError.write("Wrote \(options.output.path)\n".data(using: .utf8)!)
    return
  }

  let encoder = try Encoder(output: options.output, width: width, height: height, fps: options.fps)
  let playbackFrames = Int((recording.durationMs / 1000 / options.speed * options.fps).rounded(.up)) + 1
  let summaryFrames = Int(options.summarySeconds * options.fps)
  let fadeFrames = Swift.max(1, options.fps * 0.6)
  for i in 0..<(playbackFrames + summaryFrames) {
    let timeMs = Swift.min(Double(i) / options.fps * options.speed * 1000, recording.durationMs)
    let fade = i < playbackFrames ? 0 : Swift.min(1, Double(i - playbackFrames + 1) / fadeFrames)
    renderer.draw(in: ctx, timeMs: timeMs, summary: fade)
    encoder.write(Data(bytes: ctx.data!, count: bytesPerRow * height))
  }
  try encoder.finish()
  FileHandle.standardError.write("Wrote \(options.output.path)\n".data(using: .utf8)!)
}

do {
  try run(Options(Array(CommandLine.arguments.dropFirst())))
} catch let error as UsageError {
  if let message = error.message { FileHandle.standardError.write("error: \(message)\n\n".data(using: .utf8)!) }
  FileHandle.standardError.write((usage + "\n").data(using: .utf8)!)
  exit(error.message == nil ? 0 : 64)
} catch {
  FileHandle.standardError.write("error: \(error)\n".data(using: .utf8)!)
  exit(1)
}
