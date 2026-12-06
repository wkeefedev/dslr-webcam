// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// The menu-bar side of the control channel: one long-lived `subscribe` connection for status,
/// plus a short connection per command. The plugin inside OBS owns the camera; this app never opens it.
@MainActor @Observable
final class ControlClient {
  struct Setting {
    var value = ""
    var choices: [String] = []
  }

  static let pickers = [
    ("iso", "ISO"), ("aperture", "Aperture"), ("whitebalance", "White Balance"),
  ]

  private(set) var connected = false
  private(set) var state = "off"  // off / starting / live / disconnected (CameraPipeline)
  private(set) var fps = 0.0
  private(set) var live = false  // live view wanted (OBS Virtual Camera on), even while starting
  private(set) var lens = ""
  private(set) var battery = ""
  private(set) var settings: [String: Setting] = [:]
  private(set) var lastError: String?
  private var events = 0

  var isLive: Bool { connected && state == "live" }

  func start() {
    let deliver: @Sendable (Data?) -> Void = { [weak self] line in
      Task { @MainActor in self?.receive(line) }
    }
    let t = Thread { ControlClient.subscribeForever(deliver) }
    t.name = "dslrcam.subscribe"
    t.start()
  }

  func setLive(_ on: Bool) { send(["cmd": "set-live", "on": on]) }
  func autofocus() { send(["cmd": "autofocus"]) }
  func set(_ name: String, _ value: String) {
    settings[name, default: Setting()].value = value
    send(["cmd": "set-config", "name": name, "value": value]) { [weak self] _ in
      self?.refresh([name])
    }
  }

  // MARK: - Status

  /// One status event (or nil when the connection dropped).
  private func receive(_ line: Data?) {
    guard let line, let msg = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
      let status = (msg["event"] ?? msg["result"]) as? [String: Any]
    else {
      connected = false
      return
    }
    connected = true
    let wasLive = state == "live"
    state = status["state"] as? String ?? "off"
    fps = status["fps"] as? Double ?? 0
    live = status["live"] as? Bool ?? false
    events += 1
    if state == "live" && (!wasLive || events.isMultiple(of: 60)) {
      refresh(["lensname", "batterylevel"] + Self.pickers.map(\.0))
    }
  }

  private func refresh(_ names: [String]) {
    for name in names {
      send(["cmd": "get-config", "name": name]) { [weak self] result in
        guard let self, let r = result as? [String: Any], let value = r["value"] as? String else {
          return
        }
        switch name {
        case "lensname": lens = value
        case "batterylevel": battery = value
        default: settings[name] = Setting(value: value, choices: r["choices"] as? [String] ?? [])
        }
      }
    }
  }

  // MARK: - I/O (blocking, off the main actor)

  private func send(_ request: [String: Any], then: ((Any?) -> Void)? = nil) {
    var req = request
    req["v"] = 1
    guard let line = try? JSONSerialization.data(withJSONObject: req) else { return }
    Task {
      let reply = await Task.detached { try? ControlClient.roundTrip(line) }.value
      let msg = reply.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      if msg?["ok"] as? Bool == true {
        lastError = nil
        then?(msg?["result"])
      } else {
        lastError = msg?["error"] as? String ?? "OBS plugin not reachable"
      }
    }
  }

  nonisolated private static var socketPath: String {
    FileManager.default.homeDirectoryForCurrentUser.appending(
      path: "Library/Application Support/DSLRCam/control.sock"
    )
    .path
  }

  nonisolated private static func connectSocket() -> Int32? {
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let path = socketPath
    guard path.utf8.count < MemoryLayout.size(ofValue: addr.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: path.utf8) }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var one: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    let rc = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    if rc != 0 {
      close(fd)
      return nil
    }
    return fd
  }

  nonisolated private static func write(_ fd: Int32, _ line: Data) -> Bool {
    (line + Data([0x0A])).withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) == $0.count }
  }

  /// Reads one newline-terminated message (max 64 KiB), keeping leftovers in `buffer`.
  nonisolated private static func readLine(_ fd: Int32, _ buffer: inout Data) -> Data? {
    var chunk = [UInt8](repeating: 0, count: 4096)
    while true {
      if let nl = buffer.firstIndex(of: 0x0A) {
        let line = buffer[buffer.startIndex..<nl]
        buffer = Data(buffer[(nl + 1)...])
        return Data(line)
      }
      guard buffer.count < 64 * 1024 else { return nil }
      let n = read(fd, &chunk, chunk.count)
      guard n > 0 else { return nil }
      buffer.append(contentsOf: chunk[0..<n])
    }
  }

  nonisolated private static func roundTrip(_ line: Data) throws -> Data {
    guard let fd = connectSocket() else { throw CocoaError(.fileNoSuchFile) }
    defer { close(fd) }
    var tv = timeval(tv_sec: 6, tv_usec: 0)  // plugin waits up to 5 s for the camera thread
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
    var buffer = Data()
    guard write(fd, line), let reply = readLine(fd, &buffer) else {
      throw CocoaError(.fileReadUnknown)
    }
    return reply
  }

  /// Reconnects every 2 s while OBS (or the plugin) is not running.
  nonisolated private static func subscribeForever(_ deliver: @escaping @Sendable (Data?) -> Void) {
    while true {
      if let fd = connectSocket() {
        var buffer = Data()
        if write(fd, Data(#"{"v":1,"cmd":"subscribe"}"#.utf8)) {
          while let line = readLine(fd, &buffer) { deliver(line) }
        }
        close(fd)
      }
      deliver(nil)
      Thread.sleep(forTimeInterval: 2)
    }
  }
}
