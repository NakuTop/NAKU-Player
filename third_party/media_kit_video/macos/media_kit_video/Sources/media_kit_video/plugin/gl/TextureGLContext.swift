import Cocoa
import OpenGL.GL
import OpenGL.GL3

public class TextureGLContext {
  private let context: CGLContextObj
  public let frameBuffer: GLuint
  public let texture: CVOpenGLTexture
  public let pixelBuffer: CVPixelBuffer

  init?(
    context: CGLContextObj,
    textureCache: CVOpenGLTextureCache,
    size: CGSize
  ) {
    guard size.width > 0, size.height > 0, size.width <= 16384, size.height <= 16384,
      CGLSetCurrentContext(context) == kCGLNoError else { return nil }
    defer { CGLSetCurrentContext(nil) }
    guard let pixelBuffer = OpenGLHelpers.createPixelBuffer(size),
      let texture = OpenGLHelpers.createTexture(textureCache, pixelBuffer),
      let frameBuffer = OpenGLHelpers.createFrameBuffer(texture: texture) else { return nil }
    self.context = context
    self.pixelBuffer = pixelBuffer
    self.texture = texture
    self.frameBuffer = frameBuffer
  }

  deinit {
    // CoreVideo owns the GL texture name. Delete only our framebuffer.
    OpenGLHelpers.deleteFrameBuffer(context, frameBuffer)
  }
}
