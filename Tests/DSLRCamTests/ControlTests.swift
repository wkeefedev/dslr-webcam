// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

final class ControlTests: XCTestCase {
  private var pipeline: CameraPipeline!
  private var camera: FakeCamera!

  override func setUpWithError() throws {
    camera = FakeCamera(jpeg: try FrameDecodeTests.jpeg())
    let cam = camera!
    pipeline = CameraPipeline(sink: CountingSink(), releaseCamera: {}, makeBackend: { cam })
    pipeline.start()
  }

  override func tearDown() { pipeline.stop() }

  private func call(_ json: String) throws -> [String: Any] {
    let out = ControlProtocol.handle(Data(json.utf8), pipeline)
    XCTAssertEqual(out.last, 0x0A, "one line per response")
    return try XCTUnwrap(JSONSerialization.jsonObject(with: out) as? [String: Any])
  }

  func testCommandsRunOnTheCameraWhenLive() throws {
    var r = try call(#"{"v":1,"id":1,"cmd":"get-config","name":"iso"}"#)
    XCTAssertEqual(r["ok"] as? Bool, false)
    XCTAssertEqual(r["error"] as? String, "camera is off")

    r = try call(#"{"v":1,"cmd":"set-live","on":true}"#)
    XCTAssertEqual(r["ok"] as? Bool, true)
    let end = Date(timeIntervalSinceNow: 3)
    while pipeline.status()["state"] as? String != "live" && Date() < end {
      Thread.sleep(forTimeInterval: 0.02)
    }
    r = try call(#"{"v":1,"id":2,"cmd":"set-config","name":"iso","value":"200"}"#)
    XCTAssertEqual(r["ok"] as? Bool, true, "\(r)")
    r = try call(#"{"v":1,"id":3,"cmd":"get-config","name":"iso"}"#)
    XCTAssertEqual((r["result"] as? [String: Any])?["value"] as? String, "200")
    XCTAssertEqual(r["id"] as? Int, 3)
    // Nikon-style name: "aperture" falls back to "f-number"
    camera.lock.withLock { camera.settings["f-number"] = "4" }
    r = try call(#"{"v":1,"cmd":"get-config","name":"aperture"}"#)
    XCTAssertEqual((r["result"] as? [String: Any])?["value"] as? String, "4")
    r = try call(#"{"v":1,"cmd":"autofocus"}"#)
    XCTAssertEqual(r["ok"] as? Bool, true)
    XCTAssertEqual(camera.lock.withLock { camera.settings["autofocusdrive"] }, "0")
  }

  func testRejectsBadRequests() throws {
    let cases: [(String, String)] = [
      ("not json", "not a JSON object"),
      ("[1,2]", "not a JSON object"),
      (#"{"v":2,"cmd":"status"}"#, "unsupported version (want 1)"),
      (#"{"v":1,"cmd":"format-card"}"#, "unknown command"),
      (#"{"v":1,"cmd":"set-config","name":"autofocusdrive","value":"1"}"#, "name not allowed"),
      (#"{"v":1,"cmd":"set-config","name":"batterylevel","value":"1"}"#, "name not allowed"),
      (#"{"v":1,"cmd":"set-config","name":"iso"}"#, "bad value"),
      (#"{"v":1,"cmd":"set-live","on":"yes"}"#, "bad value"),
      (String(repeating: " ", count: ControlProtocol.maxLine + 1), "message too large"),
    ]
    for (req, error) in cases {
      let r = try call(req)
      XCTAssertEqual(r["ok"] as? Bool, false, req)
      XCTAssertEqual(r["error"] as? String, error, String(req.prefix(60)))
    }
    XCTAssertEqual(camera.lock.withLock { camera.settings.count }, 1, "nothing was written")
  }

  func testSocketRoundTripAndPermissions() throws {
    let dir = "/tmp/dslrcam-test-\(getpid())"
    let path = dir + "/control.sock"
    let server = ControlServer(path: path, camera: pipeline)
    try server.start()
    defer {
      server.stop()
      try? FileManager.default.removeItem(atPath: dir)
    }
    let perms = { (p: String) in
      (try FileManager.default.attributesOfItem(atPath: p)[.posixPermissions] as? Int)
    }
    XCTAssertEqual(try perms(dir), 0o700)
    XCTAssertEqual(try perms(path), 0o600)

    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    defer { close(fd) }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: path.utf8) }
    let rc = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    XCTAssertEqual(rc, 0)
    let req = Data("{\"v\":1,\"id\":9,\"cmd\":\"status\"}\nbroken\n".utf8)
    _ = req.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
    var got = Data()
    var buf = [UInt8](repeating: 0, count: 4096)
    let end = Date(timeIntervalSinceNow: 3)
    while got.filter({ $0 == 0x0A }).count < 2 && Date() < end {
      let n = read(fd, &buf, buf.count)
      if n <= 0 { break }
      got.append(contentsOf: buf[0..<n])
    }
    let lines = got.split(separator: 0x0A).compactMap {
      try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any]
    }
    XCTAssertEqual(lines.count, 2)
    XCTAssertEqual((lines.first?["result"] as? [String: Any])?["state"] as? String, "off")
    XCTAssertEqual(lines.last?["ok"] as? Bool, false, "bad line answered, connection kept")
  }
}
