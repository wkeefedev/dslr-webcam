// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation
import Observation
import SystemExtensions

/// Asks macOS to install (activate) or remove the bundled camera extension.
@MainActor @Observable
final class ExtensionInstaller: NSObject {
  static let extensionID = "dev.wk.DSLRCam.Extension"

  private(set) var status = "Camera extension: not checked"

  func activate() {
    submit(.activationRequest(forExtensionWithIdentifier: Self.extensionID, queue: .main))
  }

  func deactivate() {
    submit(.deactivationRequest(forExtensionWithIdentifier: Self.extensionID, queue: .main))
  }

  private func submit(_ request: OSSystemExtensionRequest) {
    // macOS only activates extensions of apps in /Applications.
    guard Bundle.main.bundlePath.hasPrefix("/Applications/") else {
      status = "Move DSLRCam to /Applications first"
      return
    }
    request.delegate = self
    status = "Camera extension: waiting for macOS…"
    OSSystemExtensionManager.shared.submitRequest(request)
  }
}

extension ExtensionInstaller: OSSystemExtensionRequestDelegate {
  nonisolated func request(
    _ request: OSSystemExtensionRequest,
    actionForReplacingExtension existing: OSSystemExtensionProperties,
    withExtension ext: OSSystemExtensionProperties
  ) -> OSSystemExtensionRequest.ReplacementAction { .replace }

  nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
    Task { @MainActor in
      status = "Approve DSLRCam in System Settings → General → Login Items & Extensions"
    }
  }

  nonisolated func request(
    _ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result
  ) {
    let text =
      result == .completed ? "Camera extension: ready" : "Camera extension: ready after restart"
    Task { @MainActor in status = text }
  }

  nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
    let text = "Camera extension failed: \(error.localizedDescription) (\((error as NSError).code))"
    Task { @MainActor in status = text }
  }
}
