// SPDX-License-Identifier: GPL-3.0-or-later
import CGphoto2
import Foundation

struct GphotoError: Error, CustomStringConvertible {
  let call: String
  let code: Int32
  var description: String { "\(call): \(String(cString: gp_result_as_string(code)))" }
}

/// libgphoto2 2.5.34. Not thread-safe: use from one thread.
final class Gphoto2Backend: CameraBackend {
  private let context = gp_context_new()
  private var camera: UnsafeMutablePointer<Camera>?
  private var file: OpaquePointer?

  /// The camlib/iolib folders inside our bundle (scripts/build-plugin.sh puts them there).
  static func useBundledDrivers() {
    let fw = Bundle(for: Gphoto2Backend.self).bundleURL.appending(path: "Contents/Frameworks")
    setenv("CAMLIBS", fw.appending(path: "camlibs").path, 1)
    setenv("IOLIBS", fw.appending(path: "iolibs").path, 1)
  }

  deinit {
    close()
    gp_context_unref(context)
  }

  func open() throws {
    close()
    try check(gp_camera_new(&camera), "gp_camera_new")
    try check(gp_camera_init(camera, context), "gp_camera_init")
    try check(gp_file_new(&file), "gp_file_new")
  }

  func close() {
    if camera != nil {
      try? setConfig("viewfinder", "0")  // live view off, mirror down (FR-06)
      gp_camera_exit(camera, context)
      gp_camera_unref(camera)
      camera = nil
    }
    if file != nil {
      gp_file_unref(file)
      file = nil
    }
  }

  func capturePreview() throws -> PreviewFrame {
    try check(gp_camera_capture_preview(camera, file, context), "capture_preview")
    var bytes: UnsafePointer<CChar>?
    var size: UInt = 0
    var mime: UnsafePointer<CChar>?
    try check(gp_file_get_data_and_size(file, &bytes, &size), "get_data")
    try check(gp_file_get_mime_type(file, &mime), "get_mime")
    guard let bytes, let mime else {
      throw GphotoError(call: "capture_preview", code: GP_ERROR_CORRUPTED_DATA)
    }
    return PreviewFrame(
      data: Data(bytes: bytes, count: Int(size)), mimeType: String(cString: mime),
      receivedAtNanos: clock_gettime_nsec_np(CLOCK_UPTIME_RAW))
  }

  /// Same rules as tools/lvprobe.c: bare widget name; toggles take 0/1, everything else text.
  func setConfig(_ name: String, _ value: String) throws {
    var widget: OpaquePointer?
    try check(gp_camera_get_single_config(camera, name, &widget, context), "get_config \(name)")
    defer { gp_widget_free(widget) }
    var type = GP_WIDGET_TEXT
    gp_widget_get_type(widget, &type)
    if type == GP_WIDGET_TOGGLE {
      var v = Int32(value) ?? 0
      try check(gp_widget_set_value(widget, &v), "set_value \(name)")
    } else {
      try check(value.withCString { gp_widget_set_value(widget, $0) }, "set_value \(name)")
    }
    try check(gp_camera_set_single_config(camera, name, widget, context), "set_config \(name)")
  }

  func config(_ name: String) throws -> (value: String, choices: [String]) {
    var widget: OpaquePointer?
    try check(gp_camera_get_single_config(camera, name, &widget, context), "get_config \(name)")
    defer { gp_widget_free(widget) }
    var type = GP_WIDGET_TEXT
    gp_widget_get_type(widget, &type)
    let value: String
    switch type {
    case GP_WIDGET_TOGGLE, GP_WIDGET_DATE:
      var v: Int32 = 0
      try check(gp_widget_get_value(widget, &v), "get_value \(name)")
      value = String(v)
    case GP_WIDGET_RANGE:
      var v: Float = 0
      try check(gp_widget_get_value(widget, &v), "get_value \(name)")
      value = String(v)
    default:
      var v: UnsafePointer<CChar>?
      try check(gp_widget_get_value(widget, &v), "get_value \(name)")
      value = v.map { String(cString: $0) } ?? ""
    }
    var choices: [String] = []
    if type == GP_WIDGET_RADIO || type == GP_WIDGET_MENU {
      for i in 0..<max(0, gp_widget_count_choices(widget)) {
        var c: UnsafePointer<CChar>?
        if gp_widget_get_choice(widget, i, &c) >= GP_OK, let c {
          choices.append(String(cString: c))
        }
      }
    }
    return (value, choices)
  }

  private func check(_ result: Int32, _ call: String) throws {
    if result < GP_OK { throw GphotoError(call: call, code: result) }
  }
}

/// Frees the camera from macOS's ptpcamerad and from vendor webcam utilities that grab it
/// (same steps as scripts/release-camera.sh). ptpcamerad respawns, so run before every open.
enum CameraRelease {
  /// launchd labels of vendor agents that claim the camera over USB. Add others here (PRs welcome).
  static let vendorAgents = ["com.canon.usa.EWCService"]  // Canon EOS Webcam Utility

  static func run() {
    for label in vendorAgents { launch("/bin/launchctl", ["bootout", "gui/\(getuid())/\(label)"]) }
    launch("/usr/bin/killall", ["ptpcamerad"])
  }

  private static func launch(_ path: String, _ args: [String]) {
    let p = Process()
    p.executableURL = URL(filePath: path)
    p.arguments = args
    p.standardOutput = FileHandle.nullDevice
    p.standardError = FileHandle.nullDevice
    try? p.run()
    p.waitUntilExit()
  }
}
