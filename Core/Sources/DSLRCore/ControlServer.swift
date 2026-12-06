// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import os

private let log = Logger(subsystem: "dev.wk.dslrcam", category: "control")

/// User-only Unix socket for the menu-bar app: directory 0700, socket 0600, peer uid checked.
/// Try it: `echo '{"v":1,"cmd":"status"}' | nc -U ~/Library/Application\ Support/DSLRCam/control.sock`
final class ControlServer: @unchecked Sendable {
  static var defaultPath: String {
    FileManager.default.homeDirectoryForCurrentUser.appending(
      path: "Library/Application Support/DSLRCam/control.sock"
    )
    .path
  }

  private let path: String
  private let camera: CameraCommands
  private let lock = NSLock()
  private var running = false
  private var listenFD: Int32 = -1

  init(path: String = ControlServer.defaultPath, camera: CameraCommands) {
    self.path = path
    self.camera = camera
  }

  private var isRunning: Bool { lock.withLock { running } }

  func start() throws {
    let dir = (path as NSString).deletingLastPathComponent
    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    guard chmod(dir, 0o700) == 0 else { throw ControlError("chmod \(dir): \(errno)") }
    var addr = sockaddr_un()
    addr.sun_family = sa_family_t(AF_UNIX)
    let maxPath = MemoryLayout.size(ofValue: addr.sun_path) - 1
    guard path.utf8.count <= maxPath else {
      throw ControlError("socket path longer than \(maxPath) bytes")
    }
    withUnsafeMutableBytes(of: &addr.sun_path) { buf in
      buf.copyBytes(from: path.utf8)
      buf[path.utf8.count] = 0
    }
    unlink(path)  // stale socket from a previous OBS run
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { throw ControlError("socket: \(errno)") }
    let ok = withUnsafePointer(to: &addr) {
      $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
        bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
      }
    }
    guard ok == 0, chmod(path, 0o600) == 0, listen(fd, 4) == 0 else {
      let e = errno
      close(fd)
      throw ControlError("bind/listen \(path): \(e)")
    }
    lock.withLock { (running, listenFD) = (true, fd) }
    spawn("dslrcam.control") { [self] in acceptLoop(fd) }
    log.info("control socket ready")
  }

  /// Threads notice within 0.2 s; the socket file is removed now.
  func stop() {
    lock.withLock { running = false }
    unlink(path)
  }

  private func acceptLoop(_ fd: Int32) {
    defer { close(fd) }
    while isRunning {
      guard readable(fd) else { continue }
      let client = accept(fd, nil, nil)
      guard client >= 0 else { continue }
      var uid = uid_t(0)
      var gid = gid_t(0)
      guard getpeereid(client, &uid, &gid) == 0, uid == getuid() else {
        log.error("refused connection from uid \(uid)")
        close(client)
        continue
      }
      var one: Int32 = 1
      setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
      spawn("dslrcam.control.client") { [self] in serve(client) }
    }
  }

  private func serve(_ fd: Int32) {
    defer { close(fd) }
    var buffer = Data()
    var subscribed = false
    var lastEvent = Date.distantPast
    var chunk = [UInt8](repeating: 0, count: 4096)
    while isRunning {
      if subscribed && Date().timeIntervalSince(lastEvent) >= 1 {
        guard
          send(
            fd, ControlProtocol.encode(["v": ControlProtocol.version, "event": camera.status()]))
        else { return }
        lastEvent = Date()
      }
      guard readable(fd) else { continue }
      let n = read(fd, &chunk, chunk.count)
      guard n > 0 else { return }  // closed or error
      buffer.append(contentsOf: chunk[0..<n])
      while let nl = buffer.firstIndex(of: 0x0A) {
        let line = buffer[buffer.startIndex..<nl]
        buffer = Data(buffer[(nl + 1)...])
        if (try? JSONSerialization.jsonObject(with: line) as? [String: Any])?["cmd"] as? String
          == "subscribe"
        {
          subscribed = true
        }
        guard send(fd, ControlProtocol.handle(Data(line), camera)) else { return }
      }
      if buffer.count > ControlProtocol.maxLine {
        _ = send(fd, ControlProtocol.handle(buffer, camera))  // "message too large"
        return
      }
    }
  }

  /// Waits up to 0.2 s for input so loops can check `running`.
  private func readable(_ fd: Int32) -> Bool {
    var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
    return poll(&p, 1, 200) > 0
  }

  private func send(_ fd: Int32, _ data: Data) -> Bool {
    data.withUnsafeBytes { buf in
      var off = 0
      while off < buf.count {
        let n = write(fd, buf.baseAddress! + off, buf.count - off)
        if n <= 0 { return false }
        off += n
      }
      return true
    }
  }

  private func spawn(_ name: String, _ body: @escaping @Sendable () -> Void) {
    let t = Thread(block: body)
    t.name = name
    t.start()
  }
}
