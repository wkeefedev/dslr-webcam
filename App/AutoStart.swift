// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import CoreMediaIO
import ServiceManagement

/// Hands-off operation: turn the camera on when an app opens OBS Virtual Camera,
/// off after a set time (macOS cannot tell us when the app leaves), launch at login, start OBS hidden.
@MainActor @Observable
final class AutoStart {
  static let obsBundleID = "com.obsproject.obs-studio"
  static let obsArguments = ["--collection", "DSLR", "--profile", "DSLR", "--minimize-to-tray"]

  /// 0 = never.
  var offAfterHours: Int = UserDefaults.standard.object(forKey: "offAfterHours") as? Int ?? 2 {
    didSet { UserDefaults.standard.set(offAfterHours, forKey: "offAfterHours") }
  }
  private(set) var liveSince: Date?
  private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
  private var wasInUse = false

  func start(_ client: ControlClient) {
    launchOBSIfNeeded()
    Task {
      while true {
        tick(client)
        try? await Task.sleep(for: .seconds(1))
      }
    }
  }

  var remaining: TimeInterval? {
    guard let liveSince, offAfterHours > 0 else { return nil }
    return max(0, Double(offAfterHours) * 3600 - Date().timeIntervalSince(liveSince))
  }

  func setLaunchAtLogin(_ on: Bool) {
    do {
      if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
    } catch {
      NSLog("DSLRCam: login item: %@", "\(error)")
    }
    launchAtLogin = SMAppService.mainApp.status == .enabled
  }

  private func tick(_ client: ControlClient) {
    // With OBS's output stopped, only a consuming app sets this flag; act on the rising edge so a camera
    // that was switched off while an app still holds it stays off.
    let inUse = Self.virtualCameraInUse()
    if inUse && !wasInUse && client.connected && !client.live { client.setLive(true) }
    wasInUse = inUse

    if client.live {
      liveSince = liveSince ?? Date()
      if remaining == 0 {
        client.setLive(false)
        liveSince = nil
      }
    } else {
      liveSince = nil
    }
  }

  private func launchOBSIfNeeded() {
    guard NSRunningApplication.runningApplications(withBundleIdentifier: Self.obsBundleID).isEmpty,
      let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.obsBundleID)
    else { return }
    let config = NSWorkspace.OpenConfiguration()
    config.arguments = Self.obsArguments
    config.activates = false
    config.hides = true
    NSWorkspace.shared.openApplication(at: url, configuration: config)
  }

  /// `kCMIODevicePropertyDeviceIsRunningSomewhere` on the "OBS Virtual Camera" device.
  static func virtualCameraInUse() -> Bool {
    func address(_ selector: Int) -> CMIOObjectPropertyAddress {
      CMIOObjectPropertyAddress(
        mSelector: CMIOObjectPropertySelector(selector),
        mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
        mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }
    let system = CMIOObjectID(kCMIOObjectSystemObject)
    var devicesAddress = address(Int(kCMIOHardwarePropertyDevices))
    var size: UInt32 = 0
    guard CMIOObjectGetPropertyDataSize(system, &devicesAddress, 0, nil, &size) == noErr else {
      return false
    }
    var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
    var used: UInt32 = 0
    guard CMIOObjectGetPropertyData(system, &devicesAddress, 0, nil, size, &used, &devices) == noErr
    else {
      return false
    }
    for device in devices {
      var nameAddress = address(Int(kCMIOObjectPropertyName))
      var name: Unmanaged<CFString>?
      let nameSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
      guard
        CMIOObjectGetPropertyData(device, &nameAddress, 0, nil, nameSize, &used, &name) == noErr,
        let cf = name?.takeRetainedValue(), cf as String == "OBS Virtual Camera"
      else { continue }
      var running: UInt32 = 0
      var runningAddress = address(Int(kCMIODevicePropertyDeviceIsRunningSomewhere))
      return CMIOObjectGetPropertyData(device, &runningAddress, 0, nil, 4, &used, &running) == noErr
        && running != 0
    }
    return false
  }
}
