// SPDX-License-Identifier: GPL-3.0-or-later
import CoreVideo
import Foundation

/// One camera connection: libgphoto2 in production, a fake in tests.
/// Synchronous: libgphoto2 is blocking and not thread-safe, so every call happens on the
/// pipeline's capture thread (control commands are queued onto it).
protocol CameraBackend: AnyObject {
  func open() throws
  /// Live view off and session closed; safe to call when not open.
  func close()
  /// Starts live view on first use.
  func capturePreview() throws -> PreviewFrame
  func setConfig(_ name: String, _ value: String) throws
  /// Current value as text, plus the allowed values for menus/radios (empty otherwise).
  func config(_ name: String) throws -> (value: String, choices: [String])
}

/// Raw bytes straight from the camera: untrusted until FrameValidator accepts them (NFR-07).
struct PreviewFrame: Sendable {
  let data: Data
  let mimeType: String  // "image/jpeg", or raw in movie mode (prior-art.md)
  let receivedAtNanos: UInt64  // CLOCK_UPTIME_RAW, the clock OBS timestamps use
}

/// Where decoded NV12 frames go: the OBS source, or the optional camera extension.
protocol FrameSink: AnyObject, Sendable {
  /// Called for every new frame; must not block. The buffer is only valid during the call.
  func push(_ frame: CVPixelBuffer, hostTimeNanos: UInt64)
}
