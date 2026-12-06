// SPDX-License-Identifier: GPL-3.0-or-later
import CoreVideo
import Foundation

// C entry points for the OBS plugin shim (Plugin/dslrcore.h).

/// (context, y, yStride, uv, uvStride, width, height, timestampNanos)
public typealias DSLRFrameCallback =
  @convention(c) (
    UnsafeMutableRawPointer?, UnsafePointer<UInt8>?, UInt32, UnsafePointer<UInt8>?, UInt32, UInt32,
    UInt32,
    UInt64
  ) -> Void

/// Hands each NV12 frame to the C shim (called on the capture thread).
final class CallbackSink: FrameSink, @unchecked Sendable {
  private let callback: DSLRFrameCallback
  private let context: UnsafeMutableRawPointer?

  init(callback: DSLRFrameCallback, context: UnsafeMutableRawPointer?) {
    self.callback = callback
    self.context = context
  }

  func push(_ frame: CVPixelBuffer, hostTimeNanos: UInt64) {
    guard CVPixelBufferLockBaseAddress(frame, .readOnly) == kCVReturnSuccess else { return }
    defer { CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
    callback(
      context,
      CVPixelBufferGetBaseAddressOfPlane(frame, 0)?.assumingMemoryBound(to: UInt8.self),
      UInt32(CVPixelBufferGetBytesPerRowOfPlane(frame, 0)),
      CVPixelBufferGetBaseAddressOfPlane(frame, 1)?.assumingMemoryBound(to: UInt8.self),
      UInt32(CVPixelBufferGetBytesPerRowOfPlane(frame, 1)),
      UInt32(CVPixelBufferGetWidth(frame)), UInt32(CVPixelBufferGetHeight(frame)), hostTimeNanos)
  }
}

/// What the C shim's handle points at: the camera pipeline and its control socket.
final class PluginCore {
  let pipeline: CameraPipeline
  let server: ControlServer

  init(sink: FrameSink, requestLive: @escaping @convention(c) (Bool) -> Void) {
    Gphoto2Backend.useBundledDrivers()
    pipeline = CameraPipeline(
      sink: sink, releaseCamera: CameraRelease.run, makeBackend: { Gphoto2Backend() })
    pipeline.onRequestLive = { requestLive($0) }
    server = ControlServer(camera: pipeline)
    pipeline.start()
    do { try server.start() } catch { NSLog("dslrcam: control socket unavailable: %@", "\(error)") }
  }
}

@_cdecl("dslrcore_create")
public func dslrcoreCreate(
  _ callback: DSLRFrameCallback, _ context: UnsafeMutableRawPointer?,
  _ requestLive: @escaping @convention(c) (Bool) -> Void
) -> UnsafeMutableRawPointer {
  let sink = CallbackSink(callback: callback, context: context)
  return Unmanaged.passRetained(PluginCore(sink: sink, requestLive: requestLive)).toOpaque()
}

@_cdecl("dslrcore_set_live")
public func dslrcoreSetLive(_ handle: UnsafeMutableRawPointer?, _ live: Bool) {
  guard let handle else { return }
  Unmanaged<PluginCore>.fromOpaque(handle).takeUnretainedValue().pipeline.setLive(live)
}

@_cdecl("dslrcore_destroy")
public func dslrcoreDestroy(_ handle: UnsafeMutableRawPointer?) {
  guard let handle else { return }
  let core = Unmanaged<PluginCore>.fromOpaque(handle).takeRetainedValue()
  core.server.stop()
  core.pipeline.stop()
}
