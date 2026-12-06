// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import CoreText
import CoreVideo
import Foundation
import VideoToolbox

/// Status frames shown instead of a black or frozen image (FR-05), at the camera's frame size.
enum Placeholder: String, CaseIterable {
  case idle = "Camera off: start OBS Virtual Camera"
  case starting = "Starting camera…"
  case disconnected = "Camera not connected"

  /// 420v frame with the message centred on a dark background; nil only if CoreVideo fails.
  func render(width: Int = 1280, height: Int = 720) -> CVPixelBuffer? {
    var bgra: CVPixelBuffer?
    let ioSurface = [kCVPixelBufferIOSurfacePropertiesKey: [String: Any]()] as CFDictionary
    guard
      CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, ioSurface, &bgra)
        == kCVReturnSuccess,
      let bgra
    else { return nil }
    CVPixelBufferLockBaseAddress(bgra, [])
    let ctx = CGContext(
      data: CVPixelBufferGetBaseAddress(bgra), width: width, height: height, bitsPerComponent: 8,
      bytesPerRow: CVPixelBufferGetBytesPerRow(bgra), space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
        | CGBitmapInfo.byteOrder32Little.rawValue)
    if let ctx {
      ctx.setFillColor(red: 0.08, green: 0.09, blue: 0.11, alpha: 1)
      ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
      let font = CTFontCreateWithName("Helvetica Neue" as CFString, CGFloat(height) / 16, nil)
      let text = NSAttributedString(
        string: rawValue,
        attributes: [
          kCTFontAttributeName as NSAttributedString.Key: font,
          kCTForegroundColorAttributeName as NSAttributedString.Key: CGColor(gray: 0.85, alpha: 1),
        ])
      let line = CTLineCreateWithAttributedString(text)
      let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)
      ctx.textPosition = CGPoint(
        x: (CGFloat(width) - bounds.width) / 2, y: (CGFloat(height) - bounds.height) / 2)
      CTLineDraw(line, ctx)
    }
    CVPixelBufferUnlockBaseAddress(bgra, [])
    guard ctx != nil else { return nil }

    var nv12: CVPixelBuffer?
    var transfer: VTPixelTransferSession?
    guard
      CVPixelBufferCreate(
        nil, width, height, kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange, ioSurface, &nv12)
        == kCVReturnSuccess, let nv12,
      VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &transfer) == noErr,
      let transfer
    else { return nil }
    defer { VTPixelTransferSessionInvalidate(transfer) }
    // Same matrix the OBS shim declares (BT.601).
    VTSessionSetProperty(
      transfer, key: kVTPixelTransferPropertyKey_DestinationYCbCrMatrix,
      value: kCVImageBufferYCbCrMatrix_ITU_R_601_4)
    return VTPixelTransferSessionTransferImage(transfer, from: bgra, to: nv12) == noErr ? nv12 : nil
  }
}
