// SPDX-License-Identifier: GPL-3.0-or-later
@preconcurrency import CoreMedia
@preconcurrency import CoreMediaIO
import Foundation
import IOKit.audio

/// The DSLRCam camera: one source stream (apps read) and one sink stream (the host app writes).
/// Until the host delivers frames, the source shows a moving test pattern.
final class DeviceSource: NSObject, CMIOExtensionDeviceSource, @unchecked Sendable {
  static let frameRate: Int32 = 30
  /// shortcut: forwards on a fixed 30 Hz tick; forward on frame arrival (with gap fill) if this extension ships.
  private static let frameDuration = CMTime(value: 1, timescale: frameRate)

  private(set) var device: CMIOExtensionDevice!
  private var sourceStream: SourceStream!
  private var sinkStream: SinkStream!

  /// All mutable state below is touched only on `queue`.
  let queue = DispatchQueue(label: "dslrcam.extension.device", qos: .userInteractive)
  private var timer: DispatchSourceTimer?
  private var sourceRunning = false
  private var sinkClient: CMIOExtensionClient?
  private var latestSinkBuffer: CMSampleBuffer?
  private var frameCount = 0
  private var pools: [Int: CVPixelBufferPool] = [:]  // by format index

  let formats: [CMIOExtensionStreamFormat]
  private let dimensions: [CMVideoDimensions] = [
    CMVideoDimensions(width: 1280, height: 720), CMVideoDimensions(width: 1920, height: 1080),
  ]
  var activeFormatIndex = 0

  init(localizedName: String) {
    formats = dimensions.map { size in
      var desc: CMFormatDescription?
      CMVideoFormatDescriptionCreate(
        allocator: kCFAllocatorDefault, codecType: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        width: size.width, height: size.height, extensions: nil, formatDescriptionOut: &desc)
      return CMIOExtensionStreamFormat(
        formatDescription: desc!, maxFrameDuration: Self.frameDuration,
        minFrameDuration: Self.frameDuration,
        validFrameDurations: nil)
    }
    super.init()
    // Stable IDs: apps remember the selected camera by device UID.
    device = CMIOExtensionDevice(
      localizedName: localizedName,
      deviceID: UUID(uuidString: "6D2C0A4E-0000-4000-8000-000000000001")!,
      legacyDeviceID: nil, source: self)
    sourceStream = SourceStream(device: self)
    sinkStream = SinkStream(device: self)
    sourceStream.stream = CMIOExtensionStream(
      localizedName: "DSLRCam", streamID: UUID(uuidString: "6D2C0A4E-0000-4000-8000-000000000002")!,
      direction: .source, clockType: .hostTime, source: sourceStream)
    sinkStream.stream = CMIOExtensionStream(
      localizedName: "DSLRCam.Sink",
      streamID: UUID(uuidString: "6D2C0A4E-0000-4000-8000-000000000003")!,
      direction: .sink, clockType: .hostTime, source: sinkStream)
    do {
      try device.addStream(sourceStream.stream)
      try device.addStream(sinkStream.stream)
    } catch {
      fatalError("cannot add streams: \(error)")  // only fails on programmer error (duplicate IDs)
    }
  }

  // MARK: CMIOExtensionDeviceSource

  var availableProperties: Set<CMIOExtensionProperty> { [.deviceTransportType, .deviceModel] }

  func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws
    -> CMIOExtensionDeviceProperties
  {
    let props = CMIOExtensionDeviceProperties(dictionary: [:])
    if properties.contains(.deviceTransportType) {
      props.transportType = kIOAudioDeviceTransportTypeVirtual
    }
    if properties.contains(.deviceModel) { props.model = "DSLRCam" }
    return props
  }

  func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}

  // MARK: Streaming (called by the stream sources)

  func startSource() {
    queue.async { [self] in
      sourceRunning = true
      let t = DispatchSource.makeTimerSource(queue: queue)
      t.schedule(
        deadline: .now(), repeating: .nanoseconds(Int(1_000_000_000 / Self.frameRate)),
        leeway: .milliseconds(1))
      t.setEventHandler { [weak self] in self?.tick() }
      timer = t
      t.resume()
    }
  }

  func stopSource() {
    queue.async { [self] in
      sourceRunning = false
      timer?.cancel()
      timer = nil
    }
  }

  func startSink(client: CMIOExtensionClient) {
    queue.async { [self] in sinkClient = client }
  }

  func stopSink() {
    queue.async { [self] in
      sinkClient = nil
      latestSinkBuffer = nil
    }
  }

  /// On `queue`: pull the newest host frame if any, then send it or a test pattern to the apps.
  private func tick() {
    guard sourceRunning else { return }
    frameCount += 1
    let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
    if let client = sinkClient {
      sinkStream.stream.consumeSampleBuffer(from: client) { [weak self] buffer, sequence, _, _, _ in
        guard let self, let buffer else { return }
        // CMSampleBuffer is immutable once made; it is only handed over to `queue` here.
        nonisolated(unsafe) let frame = buffer
        self.queue.async {
          self.latestSinkBuffer = frame
          self.sinkStream.stream.notifyScheduledOutputChanged(
            CMIOExtensionScheduledOutput(sequenceNumber: sequence, hostTimeInNanoseconds: now))
        }
      }
    }
    if let buffer = latestSinkBuffer {
      sourceStream.stream.send(buffer, discontinuity: [], hostTimeInNanoseconds: now)
    } else if let pattern = makePatternBuffer(hostTime: now) {
      sourceStream.stream.send(pattern, discontinuity: [], hostTimeInNanoseconds: now)
    }
  }

  private func makePatternBuffer(hostTime: UInt64) -> CMSampleBuffer? {
    guard let pool = pool(forFormat: activeFormatIndex) else { return nil }
    var pixelBuffer: CVPixelBuffer?
    guard
      CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &pixelBuffer)
        == kCVReturnSuccess,
      let pixelBuffer, TestPattern.fill(pixelBuffer, frame: frameCount)
    else { return nil }
    var format: CMFormatDescription?
    CMVideoFormatDescriptionCreateForImageBuffer(
      allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescriptionOut: &format)
    var timing = CMSampleTimingInfo(
      duration: Self.frameDuration,
      presentationTimeStamp: CMTime(value: CMTimeValue(hostTime), timescale: 1_000_000_000),
      decodeTimeStamp: .invalid)
    var sample: CMSampleBuffer?
    guard let format,
      CMSampleBufferCreateReadyWithImageBuffer(
        allocator: kCFAllocatorDefault, imageBuffer: pixelBuffer, formatDescription: format,
        sampleTiming: &timing, sampleBufferOut: &sample) == noErr
    else { return nil }
    return sample
  }

  private func pool(forFormat index: Int) -> CVPixelBufferPool? {
    if let pool = pools[index] { return pool }
    let size = dimensions[index]
    let attrs: [CFString: Any] = [
      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      kCVPixelBufferWidthKey: size.width, kCVPixelBufferHeightKey: size.height,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
    ]
    var pool: CVPixelBufferPool?
    CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &pool)
    pools[index] = pool
    return pool
  }
}

/// Stream that apps (Zoom, FaceTime...) read.
final class SourceStream: NSObject, CMIOExtensionStreamSource, @unchecked Sendable {
  unowned let device: DeviceSource
  var stream: CMIOExtensionStream!

  init(device: DeviceSource) { self.device = device }

  var formats: [CMIOExtensionStreamFormat] { device.formats }

  var availableProperties: Set<CMIOExtensionProperty> {
    [.streamActiveFormatIndex, .streamFrameDuration]
  }

  func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws
    -> CMIOExtensionStreamProperties
  {
    let props = CMIOExtensionStreamProperties(dictionary: [:])
    if properties.contains(.streamActiveFormatIndex) {
      props.activeFormatIndex = device.activeFormatIndex
    }
    if properties.contains(.streamFrameDuration) {
      props.frameDuration = CMTime(value: 1, timescale: DeviceSource.frameRate)
    }
    return props
  }

  func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {
    if let index = streamProperties.activeFormatIndex, device.formats.indices.contains(index) {
      device.activeFormatIndex = index
    }
  }

  func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool { true }
  func startStream() throws { device.startSource() }
  func stopStream() throws { device.stopSource() }
}

/// Stream the host app writes processed frames into.
final class SinkStream: NSObject, CMIOExtensionStreamSource, @unchecked Sendable {
  unowned let device: DeviceSource
  var stream: CMIOExtensionStream!
  private var client: CMIOExtensionClient?

  init(device: DeviceSource) { self.device = device }

  var formats: [CMIOExtensionStreamFormat] { device.formats }

  var availableProperties: Set<CMIOExtensionProperty> {
    [
      .streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize,
      .streamSinkBuffersRequiredForStartup,
    ]
  }

  func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws
    -> CMIOExtensionStreamProperties
  {
    let props = CMIOExtensionStreamProperties(dictionary: [:])
    if properties.contains(.streamActiveFormatIndex) {
      props.activeFormatIndex = device.activeFormatIndex
    }
    if properties.contains(.streamFrameDuration) {
      props.frameDuration = CMTime(value: 1, timescale: DeviceSource.frameRate)
    }
    // Queue depth 1: the latest frame wins, stale frames are dropped.
    if properties.contains(.streamSinkBufferQueueSize) { props.sinkBufferQueueSize = 1 }
    if properties.contains(.streamSinkBuffersRequiredForStartup) {
      props.sinkBuffersRequiredForStartup = 1
    }
    return props
  }

  func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {
    if let index = streamProperties.activeFormatIndex, device.formats.indices.contains(index) {
      device.activeFormatIndex = index
    }
  }

  /// Only our host app may write frames (NFR-07). shortcut: matches the signing identifier only, not the team
  /// ID; add a team-ID check once builds are signed with a Developer ID.
  func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
    guard client.signingID == "dev.wk.DSLRCam" else { return false }
    self.client = client
    return true
  }

  func startStream() throws {
    guard let client else { throw CocoaError(.featureUnsupported) }
    device.startSink(client: client)
  }

  func stopStream() throws { device.stopSink() }
}
