import FlutterMacOS
import OpenGL.GL
import OpenGL.GL3

#if SWIFT_PACKAGE
  import Mpv
#endif

public class TextureHW: NSObject, FlutterTexture, ResizableTextureProtocol {
  public typealias UpdateCallback = () -> Void

  private let handle: OpaquePointer
  private let updateCallback: UpdateCallback
  private let pixelFormat: CGLPixelFormatObj
  private let context: CGLContextObj
  private let textureCache: CVOpenGLTextureCache
  private var renderContext: OpaquePointer?
  private var textureContexts = SwappableObjectManager<TextureGLContext>(
    objects: [],
    skipCheckArgs: true
  )

  init?(
    handle: OpaquePointer,
    updateCallback: @escaping UpdateCallback
  ) {
    guard let pixelFormat = OpenGLHelpers.createPixelFormat() else { return nil }
    guard let context = OpenGLHelpers.createContext(pixelFormat) else {
      OpenGLHelpers.deletePixelFormat(pixelFormat)
      return nil
    }
    guard let textureCache = OpenGLHelpers.createTextureCache(context, pixelFormat) else {
      OpenGLHelpers.deleteContext(context)
      OpenGLHelpers.deletePixelFormat(pixelFormat)
      return nil
    }
    self.handle = handle
    self.updateCallback = updateCallback
    self.pixelFormat = pixelFormat
    self.context = context
    self.textureCache = textureCache

    super.init()

    // Probe sharing before creating an mpv renderer. Freeing a live mpv
    // render context would disable video, so choose the SW fallback here.
    guard TextureGLContext(context: context, textureCache: textureCache,
      size: CGSize(width: 16, height: 16)) != nil, initMPV() else { return nil }
  }

  deinit {
    disposePixelBuffer()
    disposeMPV()
    OpenGLHelpers.deleteTextureCache(textureCache)
    OpenGLHelpers.deletePixelFormat(pixelFormat)

    OpenGLHelpers.deleteContext(context)
  }

  public func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    textureContexts.readCurrent { Unmanaged.passRetained($0.pixelBuffer) }
  }

  public func dispose() {
    disposeMPV()
    disposePixelBuffer()
  }

  private func initMPV() -> Bool {
    guard CGLSetCurrentContext(context) == kCGLNoError else { return false }
    defer {
      OpenGLHelpers.checkError("initMPV")
      CGLSetCurrentContext(nil)
    }
    var procAddress = mpv_opengl_init_params(
      get_proc_address: {
        (ctx, name) in
        return TextureHW.getProcAddress(ctx, name)
      },
      get_proc_address_ctx: nil
    )

    let status = MPV_RENDER_API_TYPE_OPENGL.withCString { api in
      withUnsafeMutablePointer(to: &procAddress) { address in
        var params = [
          mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(mutating: api)),
          mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, data: address),
          mpv_render_param(),
        ]
        return media_kit_mpv_render_context_create(&renderContext, handle, &params)
      }
    }
    guard status >= 0, renderContext != nil else {
      NSLog("TextureGL: renderer creation failed (%d)", status)
      return false
    }
    media_kit_mpv_render_context_set_update_callback(
      renderContext,
      { ctx in
        guard let ctx = ctx else { return }
        // updateCallback only enqueues work, never calls libmpv inline.
        Unmanaged<TextureHW>.fromOpaque(ctx).takeUnretainedValue().updateCallback()
      },
      Unmanaged.passUnretained(self).toOpaque()
    )
    return true
  }

  private func disposeMPV() {
    guard let renderContext = renderContext else { return }
    CGLSetCurrentContext(context)
    defer {
      OpenGLHelpers.checkError("disposeMPV")
      CGLSetCurrentContext(nil)
    }

    media_kit_mpv_render_context_set_update_callback(renderContext, nil, nil)
    media_kit_mpv_render_context_free(renderContext)
    self.renderContext = nil
  }

  public func resize(_ size: CGSize) {
    guard size.width > 0, size.height > 0 else { return }
    disposePixelBuffer()

    // Under GPU memory pressure keep the stream alive with a smaller
    // presentation surface. Never replace a live decoder during a resize.
    var target = size
    while target.width >= 1 && target.height >= 1 {
      if allocateSurfaces(target) {
        if target != size {
          NSLog("TextureGL: reduced presentation size to \(target)")
        }
        return
      }
      CVOpenGLTextureCacheFlush(textureCache, 0)
      target = CGSize(width: floor(target.width / 2), height: floor(target.height / 2))
    }
    NSLog("TextureGL: could not allocate a presentation surface")
  }

  private func allocateSurfaces(_ size: CGSize) -> Bool {
    var surfaces = [TextureGLContext]()
    for _ in 0..<3 {
      guard let surface = TextureGLContext(
        context: context, textureCache: textureCache, size: size
      ) else { return false }
      surfaces.append(surface)
    }
    textureContexts.reinit(objects: surfaces)
    return true
  }

  private func disposePixelBuffer() {
    textureContexts.reinit(objects: [], skipCheckArgs: true)
    CVOpenGLTextureCacheFlush(textureCache, 0)
  }

  public func render(_ size: CGSize) {
    guard let renderContext = renderContext, let surface = textureContexts.nextAvailable()
    else { return }
    guard CGLSetCurrentContext(context) == kCGLNoError else {
      textureContexts.recycle(surface)
      return
    }
    defer {
      glBindFramebuffer(GLenum(GL_FRAMEBUFFER), 0)
      OpenGLHelpers.checkError("render")
      CGLSetCurrentContext(nil)
    }

    glBindFramebuffer(GLenum(GL_FRAMEBUFFER), surface.frameBuffer)
    var fbo = mpv_opengl_fbo(
      fbo: Int32(surface.frameBuffer),
      w: Int32(CVPixelBufferGetWidth(surface.pixelBuffer)),
      h: Int32(CVPixelBufferGetHeight(surface.pixelBuffer)),
      internal_format: 0
    )
    let status = withUnsafeMutablePointer(to: &fbo) { fboPtr in
      var params = [
        mpv_render_param(type: MPV_RENDER_PARAM_OPENGL_FBO, data: fboPtr),
        mpv_render_param(),
      ]
      return media_kit_mpv_render_context_render(renderContext, &params)
    }
    guard status >= 0 else {
      textureContexts.recycle(surface)
      return
    }
    glFlush()
    textureContexts.pushAsReady(surface)
  }

  static private func getProcAddress(
    _ ctx: UnsafeMutableRawPointer?,
    _ name: UnsafePointer<Int8>?
  ) -> UnsafeMutableRawPointer? {
    let symbol: CFString = CFStringCreateWithCString(
      kCFAllocatorDefault,
      name,
      kCFStringEncodingASCII
    )
    let indentifier = CFBundleGetBundleWithIdentifier(
      "com.apple.opengl" as CFString
    )
    let addr = CFBundleGetFunctionPointerForName(indentifier, symbol)

    if addr == nil {
      NSLog("Cannot get OpenGL function pointer!")
    }
    return addr
  }
}
