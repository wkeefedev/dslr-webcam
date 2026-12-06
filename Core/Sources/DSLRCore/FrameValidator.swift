// SPDX-License-Identifier: GPL-3.0-or-later
import Foundation

/// Structural checks on camera bytes before any decoder sees them (NFR-07/08).
enum FrameValidator {
  static let maxBytes = 4 << 20
  static let maxDimension = 4096

  /// Width and height of a well-formed JPEG, found by walking its marker segments; nil if malformed.
  static func jpegSize(_ data: Data, mimeType: String) -> (width: Int, height: Int)? {
    guard mimeType == "image/jpeg", data.count >= 4, data.count <= maxBytes else { return nil }
    return data.withUnsafeBytes { (b: UnsafeRawBufferPointer) -> (Int, Int)? in
      guard b[0] == 0xFF, b[1] == 0xD8 else { return nil }
      var i = 2
      while i + 4 <= b.count {
        guard b[i] == 0xFF else { return nil }
        let marker = b[i + 1]
        if marker == 0xFF {
          i += 1
          continue
        }  // fill byte
        // SOI/EOI/SOS before SOF
        if marker == 0xD8 || marker == 0xD9 || marker == 0xDA { return nil }
        let length = Int(b[i + 2]) << 8 | Int(b[i + 3])
        guard length >= 2, i + 2 + length <= b.count else { return nil }
        if (0xC0...0xC2).contains(marker) {  // baseline, extended, progressive
          guard length >= 8 else { return nil }
          let h = Int(b[i + 5]) << 8 | Int(b[i + 6])
          let w = Int(b[i + 7]) << 8 | Int(b[i + 8])
          guard (1...maxDimension).contains(w), (1...maxDimension).contains(h) else { return nil }
          return (w, h)
        }
        i += 2 + length
      }
      return nil
    }
  }
}
