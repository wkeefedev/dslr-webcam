// SPDX-License-Identifier: GPL-3.0-or-later
import CoreVideo
import XCTest

/// Camera stand-in returning one real JPEG; counts opens/closes.
final class FakeCamera: CameraBackend, @unchecked Sendable {
  let jpeg: Data
  let lock = NSLock()
  var opens = 0
  var closes = 0
  var isOpen = false
  var failOpen = false
  var releases = 0
  init(jpeg: Data) { self.jpeg = jpeg }
  func open() throws {
    try lock.withLock {
      if failOpen { throw CocoaError(.fileNoSuchFile) }
      opens += 1
      isOpen = true
    }
  }
  func close() {
    lock.withLock {
      if isOpen { closes += 1 }
      isOpen = false
    }
  }
  func capturePreview() throws -> PreviewFrame {
    Thread.sleep(forTimeInterval: 0.01)
    return PreviewFrame(data: jpeg, mimeType: "image/jpeg", receivedAtNanos: 0)
  }
  var settings: [String: String] = ["iso": "100"]
  func setConfig(_ name: String, _ value: String) throws {
    lock.withLock { settings[name] = value }
  }
  func config(_ name: String) throws -> (value: String, choices: [String]) {
    try lock.withLock {
      guard let v = settings[name] else { throw CocoaError(.featureUnsupported) }
      return (v, ["100", "200"])
    }
  }
}

final class CountingSink: FrameSink, @unchecked Sendable {
  let lock = NSLock()
  var sizes: [Int] = []  // width of each pushed frame
  func push(_ frame: CVPixelBuffer, hostTimeNanos: UInt64) {
    lock.withLock { sizes.append(CVPixelBufferGetWidth(frame)) }
  }
  var count: Int { lock.withLock { sizes.count } }
}

final class CameraPipelineTests: XCTestCase {
  private func until(_ timeout: Double = 3, _ condition: () -> Bool) -> Bool {
    let end = Date(timeIntervalSinceNow: timeout)
    while !condition() && Date() < end { Thread.sleep(forTimeInterval: 0.02) }
    return condition()
  }

  func testLiveFollowsSwitchAndPlaceholdersWhenOff() throws {
    let jpeg = try XCTUnwrap(FrameDecodeTests.jpeg(width: 960, height: 640))
    let camera = FakeCamera(jpeg: jpeg)
    let sink = CountingSink()
    let pipeline = CameraPipeline(
      sink: sink, releaseCamera: { camera.lock.withLock { camera.releases += 1 } },
      makeBackend: { camera })
    pipeline.start()
    XCTAssertTrue(until { sink.count >= 1 }, "idle placeholder shown")
    Thread.sleep(forTimeInterval: 0.5)
    XCTAssertEqual(camera.lock.withLock { camera.opens }, 0, "camera stays closed while off")
    XCTAssertLessThan(sink.count, 3, "placeholder at ~1 fps, not a busy loop")

    pipeline.setLive(true)
    let before = sink.count
    XCTAssertTrue(until { sink.count > before + 10 }, "live frames flow")
    XCTAssertEqual(camera.lock.withLock { camera.opens }, 1)

    pipeline.setLive(false)
    XCTAssertTrue(
      until { camera.lock.withLock { camera.closes } == 1 }, "camera closed when switched off")
    pipeline.stop()
    XCTAssertEqual(camera.lock.withLock { camera.releases }, 1)
  }

  func testDisconnectedCameraRetriesWithPlaceholder() throws {
    let camera = FakeCamera(jpeg: Data())
    camera.failOpen = true
    let sink = CountingSink()
    let pipeline = CameraPipeline(sink: sink, releaseCamera: {}, makeBackend: { camera })
    pipeline.setLive(true)
    pipeline.start()
    XCTAssertTrue(until { sink.count >= 4 }, "starting/disconnected frames while retrying")
    camera.lock.withLock { camera.failOpen = false }
    XCTAssertTrue(
      until(6) { camera.lock.withLock { camera.opens } == 1 }, "reconnects once the camera is back")
    pipeline.stop()
    XCTAssertFalse(camera.lock.withLock { camera.isOpen }, "stop closes the camera")
  }

  func testPlaceholdersRenderAsNV12() throws {
    for p in Placeholder.allCases {
      let image = try XCTUnwrap(p.render(), "\(p)")
      XCTAssertEqual(
        CVPixelBufferGetPixelFormatType(image), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
    }
  }
}
