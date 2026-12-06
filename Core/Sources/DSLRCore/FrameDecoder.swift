// SPDX-License-Identifier: GPL-3.0-or-later
import CoreMedia
import VideoToolbox

/// Hardware JPEG → 420v (NV12 video range) via VideoToolbox. Call from one thread only.
final class FrameDecoder {
  private var session: VTDecompressionSession?
  private var format: CMVideoFormatDescription?
  private var size = (width: 0, height: 0)

  deinit { invalidate() }

  /// `width`/`height` must come from FrameValidator for these bytes.
  func decode(_ jpeg: Data, width: Int, height: Int) -> CVPixelBuffer? {
    if session == nil || size != (width, height) {
      invalidate()
      guard makeSession(width: width, height: height) else { return nil }
    }
    guard let session, let format, let sample = sampleBuffer(jpeg, format: format) else {
      return nil
    }
    final class Box: @unchecked Sendable { var image: CVPixelBuffer? }
    let box = Box()
    let status = VTDecompressionSessionDecodeFrame(
      session, sampleBuffer: sample, flags: [], infoFlagsOut: nil
    ) {
      status, _, image, _, _ in
      if status == noErr { box.image = image }
    }
    VTDecompressionSessionWaitForAsynchronousFrames(session)
    if status == kVTInvalidSessionErr { invalidate() }
    return status == noErr ? box.image : nil
  }

  private func makeSession(width: Int, height: Int) -> Bool {
    var fmt: CMVideoFormatDescription?
    guard
      CMVideoFormatDescriptionCreate(
        allocator: nil, codecType: kCMVideoCodecType_JPEG, width: Int32(width),
        height: Int32(height),
        extensions: nil, formatDescriptionOut: &fmt) == noErr, let fmt
    else { return false }
    let attrs: [CFString: Any] = [
      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
      kCVPixelBufferIOSurfacePropertiesKey: [String: Any](),
    ]
    var s: VTDecompressionSession?
    guard
      VTDecompressionSessionCreate(
        allocator: nil, formatDescription: fmt, decoderSpecification: nil,
        imageBufferAttributes: attrs as CFDictionary, outputCallback: nil,
        decompressionSessionOut: &s) == noErr
    else { return false }
    session = s
    format = fmt
    size = (width, height)
    return true
  }

  private func sampleBuffer(_ data: Data, format: CMVideoFormatDescription) -> CMSampleBuffer? {
    var block: CMBlockBuffer?
    guard
      CMBlockBufferCreateWithMemoryBlock(
        allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil,
        customBlockSource: nil,
        offsetToData: 0, dataLength: data.count, flags: kCMBlockBufferAssureMemoryNowFlag,
        blockBufferOut: &block) == noErr, let block,
      data.withUnsafeBytes({
        CMBlockBufferReplaceDataBytes(
          with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0,
          dataLength: data.count)
      }) == noErr
    else { return nil }
    var sample: CMSampleBuffer?
    var count = data.count
    guard
      CMSampleBufferCreateReady(
        allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: 1,
        sampleTimingEntryCount: 0,
        sampleTimingArray: nil, sampleSizeEntryCount: 1, sampleSizeArray: &count,
        sampleBufferOut: &sample) == noErr
    else { return nil }
    return sample
  }

  private func invalidate() {
    if let session { VTDecompressionSessionInvalidate(session) }
    session = nil
    format = nil
  }
}
