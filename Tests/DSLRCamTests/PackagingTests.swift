// SPDX-License-Identifier: GPL-3.0-or-later
import XCTest

final class PackagingTests: XCTestCase {
  /// macOS only activates a system extension from this exact place inside the app bundle.
  func testCameraExtensionIsEmbedded() {
    let ext = Bundle.main.bundleURL
      .appendingPathComponent("Contents/Library/SystemExtensions")
      .appendingPathComponent("dev.wk.DSLRCam.Extension.systemextension")
    XCTAssertTrue(FileManager.default.fileExists(atPath: ext.path), ext.path)
  }
}
