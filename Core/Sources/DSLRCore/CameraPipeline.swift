// SPDX-License-Identifier: GPL-3.0-or-later
import CoreVideo
import Foundation
import os

private let log = Logger(subsystem: "dev.wk.dslrcam", category: "pipeline")

/// Owns the camera on one dedicated thread. While live: open → capture → validate → decode → sink,
/// reopening with back-off after errors or a USB detach (FR-07, first rung). While not live, or while the
/// camera is missing: the camera is closed and a status frame goes out once a second (FR-05/06).
final class CameraPipeline: CameraCommands, @unchecked Sendable {
  private let sink: FrameSink
  private let makeBackend: () -> CameraBackend
  private let releaseCamera: () -> Void
  private let lock = NSLock()
  private var running = false
  private var live = false
  private let finished = DispatchSemaphore(value: 0)
  // Capture thread only. Placeholders match the camera's frame size so OBS's framing doesn't jump.
  private var placeholders: [Placeholder: CVPixelBuffer] = [:]
  private var frameSize = (width: 1280, height: 720)
  /// Run on the capture thread; nil = camera not open.
  private var jobs: [(CameraBackend?) -> Void] = []
  private var state = "off"
  private var fps = 0.0

  init(
    sink: FrameSink, releaseCamera: @escaping () -> Void, makeBackend: @escaping () -> CameraBackend
  ) {
    self.sink = sink
    self.releaseCamera = releaseCamera
    self.makeBackend = makeBackend
  }

  private var isRunning: Bool { lock.withLock { running } }
  private var wantsCamera: Bool { lock.withLock { running && live } }

  func start() {
    lock.withLock { running = true }
    let t = Thread { [self] in
      run()
      finished.signal()
    }
    t.name = "dslrcam.capture"
    t.qualityOfService = .userInteractive
    t.start()
  }

  /// Set once before start(): how a control client's set-live reaches OBS (it then calls setLive).
  /// Unset (tests): set-live switches live view directly.
  var onRequestLive: ((Bool) -> Void)?

  func requestLive(_ on: Bool) {
    if let onRequestLive { onRequestLive(on) } else { setLive(on) }
  }

  /// Any thread. Takes effect within ~0.1 s (or one frame).
  func setLive(_ on: Bool) {
    lock.withLock { live = on }
    log.info("live view \(on ? "on" : "off", privacy: .public)")
  }

  /// Blocks until the capture thread has closed the camera; no sink calls after it returns.
  func stop() {
    lock.withLock { running = false }
    finished.wait()
    drain(nil)  // anyone still waiting gets "camera is off"
  }

  func status() -> [String: Any] {
    lock.withLock { ["state": state, "live": live, "fps": (fps * 10).rounded() / 10] }
  }

  /// Runs `body` on the capture thread between frames (libgphoto2 has one owner); waits up to 5 s.
  func onCamera(_ body: @escaping (CameraBackend) throws -> Any) throws -> Any {
    final class Box: @unchecked Sendable {
      var result: Result<Any, Error> = .failure(ControlError("timed out"))
    }
    let box = Box()
    let done = DispatchSemaphore(value: 0)
    lock.withLock {
      jobs.append { camera in
        box.result =
          camera.map { c in Result { try body(c) } } ?? .failure(ControlError("camera is off"))
        done.signal()
      }
    }
    _ = done.wait(timeout: .now() + 5)
    return try box.result.get()
  }

  private func drain(_ camera: CameraBackend?) {
    let pending = lock.withLock {
      defer { jobs = [] }
      return jobs
    }
    for job in pending { job(camera) }
  }

  private func setState(_ s: String, fps f: Double = 0) { lock.withLock { (state, fps) = (s, f) } }

  private func run() {
    let backend = makeBackend()
    let decoder = FrameDecoder()
    var backoff = 0.5
    while isRunning {
      guard wantsCamera else {
        setState("off")
        show(.idle)
        wait(seconds: 1) { self.wantsCamera }
        continue
      }
      setState("starting")
      show(.starting)
      releaseCamera()
      do {
        try backend.open()
      } catch {
        log.info(
          "open failed: \(String(describing: error), privacy: .public); retry in \(backoff)s")
        setState("disconnected")
        show(.disconnected)
        wait(seconds: backoff) { !self.wantsCamera }
        backoff = min(backoff * 2, 5)
        continue
      }
      log.info("camera open")
      backoff = 0.5
      setState("live")
      capture(backend, decoder)
      backend.close()
    }
  }

  /// Runs until live view is switched off or 10 captures in a row fail (session gone).
  private func capture(_ backend: CameraBackend, _ decoder: FrameDecoder) {
    var failures = 0
    var rejected = 0
    var stats = (frames: 0, decodeNanos: UInt64(0), since: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
    while wantsCamera && failures < 10 {
      drain(backend)
      let frame: PreviewFrame
      do {
        frame = try backend.capturePreview()
        failures = 0
      } catch {
        // busy (0xA102) is normal now and then
        failures += 1
        Thread.sleep(forTimeInterval: 0.02)
        continue
      }
      let t0 = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
      guard let size = FrameValidator.jpegSize(frame.data, mimeType: frame.mimeType),
        let image = decoder.decode(frame.data, width: size.width, height: size.height)
      else {
        rejected += 1
        if rejected.isMultiple(of: 30) {
          log.error("\(rejected) frames rejected (\(frame.mimeType, privacy: .public))")
        }
        continue
      }
      if frameSize != size {
        frameSize = size
        placeholders = [:]
      }
      sink.push(image, hostTimeNanos: frame.receivedAtNanos)
      let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
      stats.frames += 1
      stats.decodeNanos += now - t0
      if now - stats.since >= 10_000_000_000 {  // NFR-01 evidence in the unified log
        let secs = Double(now - stats.since) / 1e9
        let decodeMs = Double(stats.decodeNanos) / Double(stats.frames) / 1e6
        log.info(
          "\(Double(stats.frames) / secs, format: .fixed(precision: 1)) fps, decode \(decodeMs, format: .fixed(precision: 2)) ms avg, rejected \(rejected)"
        )
        setState("live", fps: Double(stats.frames) / secs)
        stats = (0, 0, now)
      }
    }
    log.info("camera closing (live \(self.wantsCamera), failures \(failures))")
  }

  private func show(_ p: Placeholder) {
    if placeholders[p] == nil {
      placeholders[p] = p.render(width: frameSize.width, height: frameSize.height)
    }
    if let image = placeholders[p] {
      sink.push(image, hostTimeNanos: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
    }
  }

  /// Sleeps up to `seconds`, waking early when `until` turns true or the pipeline stops.
  private func wait(seconds: Double, until: () -> Bool) {
    let end = Date(timeIntervalSinceNow: seconds)
    while isRunning && !until() && Date() < end {
      drain(nil)
      Thread.sleep(forTimeInterval: 0.05)
    }
  }
}
