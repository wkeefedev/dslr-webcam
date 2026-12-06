// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

struct ControlError: Error, CustomStringConvertible {
  let description: String
  init(_ d: String) { description = d }
}

/// What the control channel needs from the camera side (CameraPipeline in production).
protocol CameraCommands: AnyObject, Sendable {
  func status() -> [String: Any]
  func onCamera(_ body: @escaping (CameraBackend) throws -> Any) throws -> Any
  /// Start/stop OBS Virtual Camera, which switches live view (FR-06).
  func requestLive(_ on: Bool)
}

/// Newline-delimited JSON, version 1. One request object per line, one response per request:
/// `{"v":1,"id":7,"cmd":"get-config","name":"iso"}` → `{"v":1,"id":7,"ok":true,"result":{...}}`.
enum ControlProtocol {
  static let version = 1
  static let maxLine = 64 * 1024
  /// Camera settings the channel may write. Everything else is refused (NFR-07).
  static let writable: Set<String> = [
    "iso", "aperture", "shutterspeed", "exposurecompensation", "whitebalance", "colortemperature",
    "autoexposuremode", "afmethod", "continuousaf", "picturestyle", "manualfocusdrive",
  ]
  /// Vendors name some widgets differently (libgphoto2 ptp2): tried in order.
  static let aliases = ["aperture": ["aperture", "f-number"]]
  static let readable = writable.union([
    "batterylevel", "lensname", "cameramodel", "autoexposuremodedial",
  ])

  /// Handles one line (without the newline). `subscribe` is answered here and streamed by the server.
  static func handle(_ line: Data, _ camera: CameraCommands) -> Data {
    var id: Any = NSNull()
    let result: Result<Any, Error>
    if line.count > maxLine {
      result = .failure(ControlError("message too large"))
    } else if let req = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] {
      id = req["id"] ?? NSNull()
      result = Result { try run(req, camera) }
    } else {
      result = .failure(ControlError("not a JSON object"))
    }
    var resp: [String: Any] = ["v": version, "id": id]
    switch result {
    case .success(let r): (resp["ok"], resp["result"]) = (true, r)
    case .failure(let e): (resp["ok"], resp["error"]) = (false, String(describing: e))
    }
    return encode(resp)
  }

  static func encode(_ object: [String: Any]) -> Data {
    var d =
      (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
      ?? Data("{}".utf8)
    d.append(0x0A)
    return d
  }

  private static func firstWorking<T>(_ name: String, _ body: (String) throws -> T) throws -> T {
    var lastError: Error = ControlError("no such setting")
    for candidate in aliases[name] ?? [name] {
      do { return try body(candidate) } catch { lastError = error }
    }
    throw lastError
  }

  private static func run(_ req: [String: Any], _ camera: CameraCommands) throws -> Any {
    guard req["v"] as? Int == version else {
      throw ControlError("unsupported version (want \(version))")
    }
    func name(_ allowed: Set<String>) throws -> String {
      guard let n = req["name"] as? String, allowed.contains(n) else {
        throw ControlError("name not allowed")
      }
      return n
    }
    switch req["cmd"] as? String {
    case "status", "subscribe":
      return camera.status()
    case "get-config":
      let n = try name(readable)
      return try camera.onCamera { c in
        let (value, choices) = try firstWorking(n) { try c.config($0) }
        return ["name": n, "value": value, "choices": choices]
      }
    case "set-config":
      let n = try name(writable)
      guard let value = req["value"] as? String, value.utf8.count <= 64 else {
        throw ControlError("bad value")
      }
      return try camera.onCamera { c in
        try firstWorking(n) { try c.setConfig($0, value) }
        return ["name": n, "value": value]
      }
    case "set-live":
      guard let on = req["on"] as? Bool else { throw ControlError("bad value") }
      camera.requestLive(on)
      return ["on": on]
    case "autofocus":
      return try camera.onCamera { c in
        try c.setConfig("autofocusdrive", "1")
        try c.setConfig("autofocusdrive", "0")
        return [String: Any]()
      }
    default:
      throw ControlError("unknown command")
    }
  }
}
