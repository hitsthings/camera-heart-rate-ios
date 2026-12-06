// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine
import AVFoundation

/// A capture format's size and frame rates, the parts that matter when choosing one.
struct CameraFormatCandidate {
  let width: Int32
  let height: Int32
  let frameRateRanges: [ClosedRange<Double>]
}

/// The smallest format (fewest pixels) that can run at `framesPerSecond`. A fingertip fills the whole
/// frame, so resolution buys nothing and small frames are cheaper to read.
func bestFormatIndex(_ candidates: [CameraFormatCandidate], framesPerSecond fps: Double) -> Int? {
  let slack = 1e-5
  return candidates.indices
    .filter { candidates[$0].frameRateRanges.contains { $0.lowerBound <= fps + slack && $0.upperBound >= fps - slack } }
    .min { Int64(candidates[$0].width) * Int64(candidates[$0].height) < Int64(candidates[$1].width) * Int64(candidates[$1].height) }
}

#if os(iOS)

public enum CameraError: Error, Equatable {
  /// The user has not allowed camera access (or the app's Info.plist lacks `NSCameraUsageDescription`).
  case notAuthorized
  /// No back camera with a torch can run at the requested frame rate.
  case noSuitableCamera
  case couldNotConfigure(String)
  /// The capture session failed while running.
  case runtime(String)
}

/// The back camera, with the torch on, delivering frames of a fingertip pressed over the lens.
///
/// Subscribing asks for camera permission if needed, picks the first lens in `lenses` that has a
/// torch and can run at the frame rate, chooses its smallest format, and starts capturing. Frames
/// arrive once the warm-up has passed, when exposure and white balance set to `lockAfterWarmUp`
/// have settled on the lit fingertip and are locked. Cancelling stops capture and turns the torch off.
/// An interruption (a phone call, the app going to the background) ends the stream normally;
/// a capture failure ends it with `CameraError.runtime`.
public final class CameraFrameSource: FrameSource {
  public typealias Frame = CVPixelBuffer

  public enum Lens: CaseIterable {
    case wide, ultraWide, telephoto

    var deviceType: AVCaptureDevice.DeviceType {
      switch self {
      case .wide: return .builtInWideAngleCamera
      case .ultraWide: return .builtInUltraWideCamera
      case .telephoto: return .builtInTelephotoCamera
      }
    }
  }

  /// How an automatic camera adjustment (exposure, white balance, focus) behaves.
  public enum Adjustment {
    /// Fixed from the start at whatever the camera last used.
    case locked
    /// Keeps adjusting throughout. Exposure that keeps adjusting can flatten the pulse.
    case continuous
    /// Adjusts during the warm-up, then locks.
    case lockAfterWarmUp
  }

  public struct Configuration {
    /// Lenses to try, most preferred first.
    public var lenses: [Lens]
    public var framesPerSecond: Double
    /// Torch brightness, 0 (off) to 1.
    public var torchLevel: Float
    public var exposure: Adjustment
    public var whiteBalance: Adjustment
    public var focus: Adjustment
    public var lowLightBoost: Bool
    /// How long to let the camera settle before delivering frames.
    public var warmUp: TimeInterval

    public init(lenses: [Lens] = [.wide, .ultraWide, .telephoto], framesPerSecond: Double = 30,
                torchLevel: Float = 1, exposure: Adjustment = .lockAfterWarmUp,
                whiteBalance: Adjustment = .lockAfterWarmUp, focus: Adjustment = .locked,
                lowLightBoost: Bool = false, warmUp: TimeInterval = 1) {
      self.lenses = lenses
      self.framesPerSecond = framesPerSecond
      self.torchLevel = torchLevel
      self.exposure = exposure
      self.whiteBalance = whiteBalance
      self.focus = focus
      self.lowLightBoost = lowLightBoost
      self.warmUp = warmUp
    }
  }

  public let configuration: Configuration
  public var framesPerSecond: Double { configuration.framesPerSecond }

  public init(configuration: Configuration = .init()) {
    self.configuration = configuration
  }

  public func frames() -> AnyPublisher<FrameEvent<CVPixelBuffer>, Error> {
    CameraPublisher(configuration: configuration).eraseToAnyPublisher()
  }
}

extension HeartRateSession {
  /// A session reading the back camera: create it, subscribe to its outputs, call `start()`.
  ///
  /// The app's Info.plist needs `NSCameraUsageDescription`; the user is asked for permission on start.
  public static func camera(_ configuration: CameraFrameSource.Configuration = .init(),
                            reducer: ColorStatReducer = .init(), options: Options = .init()) -> HeartRateSession {
    HeartRateSession(source: CameraFrameSource(configuration: configuration), reducer: reducer, options: options)
  }
}

private struct CameraPublisher: Publisher {
  typealias Output = FrameEvent<CVPixelBuffer>
  typealias Failure = Error

  let configuration: CameraFrameSource.Configuration

  func receive<S: Subscriber>(subscriber: S) where S.Input == Output, S.Failure == Error {
    let subscription = CameraSubscription(configuration: configuration, subscriber: AnySubscriber(subscriber))
    subscriber.receive(subscription: subscription)
    subscription.begin()
  }
}

private final class CameraSubscription: NSObject, Subscription, AVCaptureVideoDataOutputSampleBufferDelegate {
  private let configuration: CameraFrameSource.Configuration
  private let lock = NSLock()
  private var subscriber: AnySubscriber<FrameEvent<CVPixelBuffer>, Error>?
  private var demand = Subscribers.Demand.none
  private var delivering = false

  // confined to `sessionQueue`
  private let sessionQueue = DispatchQueue(label: "CameraHeartRate.CameraFrameSource.session")
  private let outputQueue = DispatchQueue(label: "CameraHeartRate.CameraFrameSource.frames")
  private var session: AVCaptureSession?
  private var device: AVCaptureDevice?
  private var observers = [NSObjectProtocol]()

  init(configuration: CameraFrameSource.Configuration, subscriber: AnySubscriber<FrameEvent<CVPixelBuffer>, Error>) {
    self.configuration = configuration
    self.subscriber = subscriber
  }

  // MARK: Subscription

  func request(_ more: Subscribers.Demand) {
    lock.lock()
    demand += more
    lock.unlock()
  }

  func cancel() {
    lock.lock()
    let wasActive = subscriber != nil
    subscriber = nil
    lock.unlock()
    if wasActive { sessionQueue.async { self.tearDown() } }
  }

  private var isActive: Bool {
    lock.lock()
    defer { lock.unlock() }
    return subscriber != nil
  }

  /// Sends `event` if the subscriber still wants one; the camera cannot wait, so unwanted frames are skipped.
  private func send(_ event: FrameEvent<CVPixelBuffer>) {
    lock.lock()
    guard delivering, let subscriber, demand > 0 else { lock.unlock(); return }
    demand -= 1
    lock.unlock()
    let more = subscriber.receive(event)
    lock.lock()
    demand += more
    lock.unlock()
  }

  private func finish(_ completion: Subscribers.Completion<Error>) {
    lock.lock()
    let subscriber = self.subscriber
    self.subscriber = nil
    lock.unlock()
    guard let subscriber else { return }
    sessionQueue.async { self.tearDown() }
    subscriber.receive(completion: completion)
  }

  // MARK: setup

  func begin() {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
      sessionQueue.async { self.startCapture() }
    case .notDetermined:
      AVCaptureDevice.requestAccess(for: .video) { granted in
        if granted {
          self.sessionQueue.async { self.startCapture() }
        } else {
          self.finish(.failure(CameraError.notAuthorized))
        }
      }
    default:
      finish(.failure(CameraError.notAuthorized))
    }
  }

  private func chooseDevice() -> (AVCaptureDevice, AVCaptureDevice.Format)? {
    let fps = configuration.framesPerSecond
    for lens in configuration.lenses {
      guard let device = AVCaptureDevice.default(lens.deviceType, for: .video, position: .back),
            configuration.torchLevel <= 0 || device.hasTorch else { continue }
      let candidates = device.formats.map { format -> CameraFormatCandidate in
        let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
        return CameraFormatCandidate(width: dims.width, height: dims.height,
                                     frameRateRanges: format.videoSupportedFrameRateRanges.map { $0.minFrameRate...$0.maxFrameRate })
      }
      if let index = bestFormatIndex(candidates, framesPerSecond: fps) {
        return (device, device.formats[index])
      }
    }
    return nil
  }

  private func startCapture() {
    guard isActive else { return }
    guard let (device, format) = chooseDevice() else { return finish(.failure(CameraError.noSuitableCamera)) }

    let session = AVCaptureSession()
    session.beginConfiguration()
    session.sessionPreset = .inputPriority
    let output = AVCaptureVideoDataOutput()
    output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    output.alwaysDiscardsLateVideoFrames = false
    output.setSampleBufferDelegate(self, queue: outputQueue)
    do {
      let input = try AVCaptureDeviceInput(device: device)
      guard session.canAddInput(input), session.canAddOutput(output) else {
        session.commitConfiguration()
        return finish(.failure(CameraError.couldNotConfigure("the camera cannot be connected to a capture session")))
      }
      session.addInput(input)
      session.addOutput(output)
    } catch {
      session.commitConfiguration()
      return finish(.failure(CameraError.couldNotConfigure(error.localizedDescription)))
    }
    session.commitConfiguration()
    self.session = session
    self.device = device

    do {
      try configure(device, format: format, warmingUp: true)
    } catch {
      return finish(.failure(CameraError.couldNotConfigure(error.localizedDescription)))
    }
    observe(session)
    session.startRunning()

    // the torch can only be lit on a running session
    do {
      try device.lockForConfiguration()
      defer { device.unlockForConfiguration() }
      if configuration.torchLevel > 0 {
        try device.setTorchModeOn(level: min(configuration.torchLevel, AVCaptureDevice.maxAvailableTorchLevel))
      }
    } catch {
      return finish(.failure(CameraError.couldNotConfigure(error.localizedDescription)))
    }

    sessionQueue.asyncAfter(deadline: .now() + configuration.warmUp) {
      guard self.isActive, let device = self.device else { return }
      do {
        try self.configure(device, format: nil, warmingUp: false)
      } catch {
        return self.finish(.failure(CameraError.couldNotConfigure(error.localizedDescription)))
      }
      self.lock.lock()
      self.delivering = true
      self.lock.unlock()
    }
  }

  /// Applies the format (when given) and the adjustment modes for the current phase.
  private func configure(_ device: AVCaptureDevice, format: AVCaptureDevice.Format?, warmingUp: Bool) throws {
    try device.lockForConfiguration()
    defer { device.unlockForConfiguration() }
    if let format {
      device.activeFormat = format
      let frameDuration = CMTime(seconds: 1 / configuration.framesPerSecond, preferredTimescale: 600_000)
      device.activeVideoMinFrameDuration = frameDuration
      device.activeVideoMaxFrameDuration = frameDuration
      if device.isLowLightBoostSupported {
        device.automaticallyEnablesLowLightBoostWhenAvailable = configuration.lowLightBoost
      }
    }

    func locks(_ adjustment: CameraFrameSource.Adjustment) -> Bool {
      switch adjustment {
      case .locked: return true
      case .continuous: return false
      case .lockAfterWarmUp: return !warmingUp
      }
    }
    // modes a device does not support are left as they are
    let exposure: AVCaptureDevice.ExposureMode = locks(configuration.exposure) ? .locked : .continuousAutoExposure
    if device.isExposureModeSupported(exposure) { device.exposureMode = exposure }
    let whiteBalance: AVCaptureDevice.WhiteBalanceMode = locks(configuration.whiteBalance) ? .locked : .continuousAutoWhiteBalance
    if device.isWhiteBalanceModeSupported(whiteBalance) { device.whiteBalanceMode = whiteBalance }
    let focus: AVCaptureDevice.FocusMode = locks(configuration.focus) ? .locked : .continuousAutoFocus
    if device.isFocusModeSupported(focus) { device.focusMode = focus }
  }

  private func observe(_ session: AVCaptureSession) {
    let center = NotificationCenter.default
    observers.append(center.addObserver(forName: .AVCaptureSessionRuntimeError, object: session, queue: nil) { [weak self] note in
      let error = note.userInfo?[AVCaptureSessionErrorKey] as? Error
      self?.finish(.failure(CameraError.runtime(error?.localizedDescription ?? "unknown capture error")))
    })
    observers.append(center.addObserver(forName: .AVCaptureSessionWasInterrupted, object: session, queue: nil) { [weak self] _ in
      self?.finish(.finished)
    })
  }

  private func tearDown() {
    observers.forEach(NotificationCenter.default.removeObserver)
    observers.removeAll()
    if let device, (try? device.lockForConfiguration()) != nil {
      if device.hasTorch { device.torchMode = .off }
      device.unlockForConfiguration()
    }
    session?.outputs.forEach { ($0 as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil, queue: nil) }
    session?.stopRunning()
    session = nil
    device = nil
  }

  // MARK: AVCaptureVideoDataOutputSampleBufferDelegate

  func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
    guard let image = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    send(.frame(image, seconds: CMSampleBufferGetOutputPresentationTimeStamp(sampleBuffer).seconds))
  }

  func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
    send(.dropped(seconds: CMSampleBufferGetOutputPresentationTimeStamp(sampleBuffer).seconds))
  }
}

#endif
