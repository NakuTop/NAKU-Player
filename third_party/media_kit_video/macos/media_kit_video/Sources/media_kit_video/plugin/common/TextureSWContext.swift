import CoreGraphics
import CoreVideo
import Foundation

public class TextureSWContext {
  public let pixelBuffer: CVPixelBuffer

  init?(size: CGSize) {
    guard size.width > 0, size.height > 0, size.width <= 16384, size.height <= 16384 else { return nil }
    let attrs: [CFString: Any] = [
      kCVPixelBufferMetalCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
      kCVPixelBufferBytesPerRowAlignmentKey: 64,
    ]
    var buffer: CVPixelBuffer?
    guard CVPixelBufferCreate(
      kCFAllocatorDefault, Int(size.width), Int(size.height),
      kCVPixelFormatType_32BGRA, attrs as CFDictionary, &buffer
    ) == kCVReturnSuccess, let buffer = buffer else { return nil }
    self.pixelBuffer = buffer
  }
}
