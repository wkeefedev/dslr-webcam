// SPDX-License-Identifier: GPL-3.0-or-later
import CoreVideo
import XCTest

final class TestPatternTests: XCTestCase {
  private func makeBuffer(_ format: OSType, _ w: Int = 1280, _ h: Int = 720) -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary
    XCTAssertEqual(CVPixelBufferCreate(nil, w, h, format, attrs, &buffer), kCVReturnSuccess)
    return buffer!
  }

  private func luma(_ b: CVPixelBuffer, x: Int, y: Int) -> UInt8 {
    CVPixelBufferLockBaseAddress(b, .readOnly)
    defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
    let base = CVPixelBufferGetBaseAddressOfPlane(b, 0)!.assumingMemoryBound(to: UInt8.self)
    return base[y * CVPixelBufferGetBytesPerRowOfPlane(b, 0) + x]
  }

  func testBarMovesAndChromaIsNeutral() {
    let b = makeBuffer(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange)
    XCTAssertTrue(TestPattern.fill(b, frame: 0))
    XCTAssertEqual(luma(b, x: 0, y: 360), 235)  // bar starts at x = 0
    XCTAssertEqual(luma(b, x: 1279, y: 360), 156)  // gradient end: 16 + 140
    XCTAssertTrue(TestPattern.fill(b, frame: 40))  // bar now at x = 320
    XCTAssertEqual(luma(b, x: 320, y: 0), 235)
    XCTAssertNotEqual(luma(b, x: 0, y: 0), 235)

    CVPixelBufferLockBaseAddress(b, .readOnly)
    let uv = CVPixelBufferGetBaseAddressOfPlane(b, 1)!.assumingMemoryBound(to: UInt8.self)
    let last = (CVPixelBufferGetHeightOfPlane(b, 1) - 1) * CVPixelBufferGetBytesPerRowOfPlane(b, 1)
    XCTAssertEqual(uv[0], 128)
    XCTAssertEqual(uv[last + 1279], 128)
    CVPixelBufferUnlockBaseAddress(b, .readOnly)
  }

  func testRejectsNonNV12() {
    XCTAssertFalse(TestPattern.fill(makeBuffer(kCVPixelFormatType_32BGRA), frame: 0))
  }
}
