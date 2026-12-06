// SPDX-License-Identifier: GPL-3.0-or-later
import CoreVideo

/// Fills an NV12 (420v) pixel buffer with a test pattern: a luma gradient whose bright bar moves with `frame`,
/// and neutral chroma. Shown while the host app sends nothing, so a black frame always means a bug.
enum TestPattern {
  static let barWidthFraction = 8  // bar is 1/8 of the width

  /// Returns false if the buffer is not a locked-able bi-planar 420v buffer.
  @discardableResult
  static func fill(_ buffer: CVPixelBuffer, frame: Int) -> Bool {
    guard
      CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      CVPixelBufferGetPlaneCount(buffer) == 2,
      CVPixelBufferLockBaseAddress(buffer, []) == kCVReturnSuccess
    else { return false }
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }

    let width = CVPixelBufferGetWidthOfPlane(buffer, 0)
    let height = CVPixelBufferGetHeightOfPlane(buffer, 0)
    let barWidth = max(1, width / barWidthFraction)
    let barStart = (frame * 8) % width  // moves 8 px per frame: a frozen frame is obvious

    let y = CVPixelBufferGetBaseAddressOfPlane(buffer, 0)!.assumingMemoryBound(to: UInt8.self)
    let yStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 0)
    for row in 0..<height {
      let line = y + row * yStride
      for col in 0..<width {
        let inBar = (col - barStart + width) % width < barWidth
        // video range: 16 (black) ... 235 (white)
        line[col] = inBar ? 235 : UInt8(16 + (col * 140) / max(1, width - 1))
      }
    }

    let uv = CVPixelBufferGetBaseAddressOfPlane(buffer, 1)!.assumingMemoryBound(to: UInt8.self)
    let uvStride = CVPixelBufferGetBytesPerRowOfPlane(buffer, 1)
    for row in 0..<CVPixelBufferGetHeightOfPlane(buffer, 1) {
      (uv + row * uvStride).update(
        repeating: 128, count: CVPixelBufferGetWidthOfPlane(buffer, 1) * 2)
    }
    return true
  }
}
