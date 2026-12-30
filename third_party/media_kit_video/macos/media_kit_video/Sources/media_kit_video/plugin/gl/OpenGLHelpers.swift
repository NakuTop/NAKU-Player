import Cocoa
import OpenGL.GL
import OpenGL.GL3

public class OpenGLHelpers {
  static public func createPixelFormat() -> CGLPixelFormatObj? {
    // from mpv
    let attributes: [CGLPixelFormatAttribute] = [
      kCGLPFAOpenGLProfile,
      CGLPixelFormatAttribute(kCGLOGLPVersion_3_2_Core.rawValue),
      kCGLPFAAccelerated,
      kCGLPFADoubleBuffer,
      kCGLPFAColorSize, _CGLPixelFormatAttribute(rawValue: 64),
      kCGLPFAColorFloat,
      kCGLPFABackingStore,
      kCGLPFAAllowOfflineRenderers,
      kCGLPFASupportsAutomaticGraphicsSwitching,
      _CGLPixelFormatAttribute(rawValue: 0),
    ]

    var npix: GLint = 0
    var pixelFormat: CGLPixelFormatObj?
    guard CGLChoosePixelFormat(attributes, &pixelFormat, &npix) == kCGLNoError else {
      return nil
    }
    return pixelFormat
  }

  static public func createContext(
    _ pixelFormat: CGLPixelFormatObj
  ) -> CGLContextObj? {
    var context: CGLContextObj?
    let error = CGLCreateContext(pixelFormat, nil, &context)
    if error != kCGLNoError {
      let errS = String(cString: CGLErrorString(error))
      NSLog(errS)
      return nil
    }

    return context
  }

  static public func createTextureCache(
    _ context: CGLContextObj,
    _ pixelFormat: CGLPixelFormatObj
  ) -> CVOpenGLTextureCache? {
    var textureCache: CVOpenGLTextureCache?

    let cvret: CVReturn = CVOpenGLTextureCacheCreate(
      kCFAllocatorDefault,
      nil,
      context,
      pixelFormat,
      nil,
      &textureCache
    )
    guard cvret == kCVReturnSuccess else { return nil }
    return textureCache
  }

  // The mpv GL attachment and Flutter's Metal texture share a BGRA IOSurface.
  // Never map it on the CPU in the hardware path.
  static func createPixelBuffer(_ size: CGSize) -> CVPixelBuffer? {
    var pixelBuffer: CVPixelBuffer?
    let attrs: [CFString: Any] = [
      kCVPixelBufferMetalCompatibilityKey: true,
      kCVPixelBufferOpenGLCompatibilityKey: true,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
    ]
    let result = CVPixelBufferCreate(
      kCFAllocatorDefault, Int(size.width), Int(size.height),
      kCVPixelFormatType_32BGRA, attrs as CFDictionary, &pixelBuffer
    )
    return result == kCVReturnSuccess ? pixelBuffer : nil
  }

  static func createTexture(
    _ textureCache: CVOpenGLTextureCache,
    _ pixelBuffer: CVPixelBuffer
  ) -> CVOpenGLTexture? {
    var texture: CVOpenGLTexture?
    let result = CVOpenGLTextureCacheCreateTextureFromImage(
      kCFAllocatorDefault, textureCache, pixelBuffer, nil, &texture
    )
    return result == kCVReturnSuccess ? texture : nil
  }

  // A 2D video surface only needs a color attachment. Depth/stencil would
  // otherwise reserve another four bytes per pixel on every buffer.
  static func createFrameBuffer(texture: CVOpenGLTexture) -> GLuint? {
    let name = CVOpenGLTextureGetName(texture)
    let target = CVOpenGLTextureGetTarget(texture)
    guard name != 0 else { return nil }
    glBindTexture(target, name)
    defer { glBindTexture(target, 0) }
    glTexParameteri(target, GLenum(GL_TEXTURE_MAG_FILTER), GL_LINEAR)
    glTexParameteri(target, GLenum(GL_TEXTURE_MIN_FILTER), GL_LINEAR)

    var frameBuffer: GLuint = 0
    glGenFramebuffers(1, &frameBuffer)
    guard frameBuffer != 0 else { return nil }
    glBindFramebuffer(GLenum(GL_FRAMEBUFFER), frameBuffer)
    defer { glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0) }
    glFramebufferTexture2D(
      GLenum(GL_FRAMEBUFFER), GLenum(GL_COLOR_ATTACHMENT0), target, name, 0
    )
    guard glCheckFramebufferStatus(GLenum(GL_FRAMEBUFFER)) == GLenum(GL_FRAMEBUFFER_COMPLETE)
    else {
      glDeleteFramebuffers(1, &frameBuffer)
      return nil
    }
    return frameBuffer
  }

  static public func deletePixelFormat(_ pixelFormat: CGLPixelFormatObj) {
    CGLReleasePixelFormat(pixelFormat)
  }

  static public func deleteContext(_ context: CGLContextObj) {
    if CGLGetCurrentContext() == context { CGLSetCurrentContext(nil) }
    CGLReleaseContext(context)
  }

  static public func deleteTextureCache(_ textureCache: CVOpenGLTextureCache) {
    CVOpenGLTextureCacheFlush(textureCache, 0)

    // 'CVOpenGLTextureCacheRelease' is unavailable: Core Foundation objects are
    // automatically memory managed
  }

  static public func deleteFrameBuffer(
    _ context: CGLContextObj,
    _ frameBuffer: GLuint
  ) {
    CGLSetCurrentContext(context)
    defer {
      OpenGLHelpers.checkError("deleteFrameBuffer")
      CGLSetCurrentContext(nil)
    }

    var frameBuffer = frameBuffer
    glDeleteFramebuffers(1, &frameBuffer)
  }

  static public func checkError(_ message: String) {
    let error = glGetError()
    if error == GL_NO_ERROR {
      return
    }

    NSLog("OpenGLHelpers: error: \(message): \(error)")
  }
}
