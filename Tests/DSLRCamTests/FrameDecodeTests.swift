// SPDX-License-Identifier: GPL-3.0-or-later
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class FrameDecodeTests: XCTestCase {
  /// A real baseline JPEG at the camera's live view size, encoded by ImageIO.
  static func jpeg(width: Int = 960, height: Int = 640) throws -> Data {
    let ctx = try XCTUnwrap(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)  // pure red: Y≈81, Cr high in video range
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let out = NSMutableData()
    let dest = try XCTUnwrap(
      CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, try XCTUnwrap(ctx.makeImage()), nil)
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    return out as Data
  }

  func testValidatorReadsSizeAndRejectsBadInput() throws {
    let good = try Self.jpeg()
    XCTAssertEqual(FrameValidator.jpegSize(good, mimeType: "image/jpeg")?.width, 960)
    XCTAssertEqual(FrameValidator.jpegSize(good, mimeType: "image/jpeg")?.height, 640)
    // movie-mode raw
    XCTAssertNil(FrameValidator.jpegSize(good, mimeType: "application/octet-stream"))
    // truncated before SOF
    XCTAssertNil(FrameValidator.jpegSize(good.prefix(40), mimeType: "image/jpeg"))
    XCTAssertNil(
      FrameValidator.jpegSize(Data([0xFF, 0xD8, 0xFF, 0xC0, 0xFF, 0xFF]), mimeType: "image/jpeg"))
    XCTAssertNil(FrameValidator.jpegSize(Data(repeating: 0, count: 100), mimeType: "image/jpeg"))
    XCTAssertNil(
      FrameValidator.jpegSize(Data(count: FrameValidator.maxBytes + 1), mimeType: "image/jpeg"))
    // SOF claiming 0x0: rejected
    let zero = Data([0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x0B, 0x08, 0, 0, 0, 0, 1, 1, 0x11, 0])
    XCTAssertNil(FrameValidator.jpegSize(zero, mimeType: "image/jpeg"))
  }

  func testDecodesToVideoRangeNV12() throws {
    let data = try Self.jpeg()
    let decoder = FrameDecoder()
    let image = try XCTUnwrap(decoder.decode(data, width: 960, height: 640))
    XCTAssertEqual(
      CVPixelBufferGetPixelFormatType(image), kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
    XCTAssertEqual(CVPixelBufferGetWidth(image), 960)
    XCTAssertEqual(CVPixelBufferGetHeight(image), 640)
    CVPixelBufferLockBaseAddress(image, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(image, .readOnly) }
    let y = CVPixelBufferGetBaseAddressOfPlane(image, 0)!.load(
      fromByteOffset: 320 * 960 + 480, as: UInt8.self)
    let uv = CVPixelBufferGetBaseAddressOfPlane(image, 1)!.assumingMemoryBound(to: UInt8.self)
    let row = CVPixelBufferGetBytesPerRowOfPlane(image, 1)
    let cr = uv[160 * row + 481]
    XCTAssertTrue((60...100).contains(Int(y)), "Y \(y)")  // red in video range, any sane matrix
    XCTAssertGreaterThan(cr, 200, "Cr \(cr)")
    XCTAssertNotNil(
      decoder.decode(try Self.jpeg(width: 640, height: 480), width: 640, height: 480), "size change"
    )
  }
}
