import CoreGraphics
import CoreVideo
import Foundation

#if SWIFT_PACKAGE
  import Mpv
#endif

#if canImport(Flutter)
  import Flutter
#elseif canImport(FlutterMacOS)
  import FlutterMacOS
#endif

public class TextureSW: NSObject, FlutterTexture, ResizableTextureProtocol {
  public typealias UpdateCallback = () -> Void

  private let handle: OpaquePointer
  private let updateCallback: UpdateCallback
  private var renderContext: OpaquePointer?
  private var textureContexts = SwappableObjectManager<TextureSWContext>(
    objects: [],
    skipCheckArgs: true
  )

  init(
    handle: OpaquePointer,
    updateCallback: @escaping UpdateCallback
  ) {
    self.handle = handle
    self.updateCallback = updateCallback

    super.init()

    initMPV()
  }

  deinit {
    disposePixelBuffer()
    disposeMPV()
  }

  public func dispose() {
    disposeMPV()
  }

  public func copyPixelBuffer() -> Unmanaged<CVPixelBuffer>? {
    textureContexts.readCurrent { Unmanaged.passRetained($0.pixelBuffer) }
  }

  private func initMPV() {
    let status = MPV_RENDER_API_TYPE_SW.withCString { api in
      var params = [
        mpv_render_param(type: MPV_RENDER_PARAM_API_TYPE, data: UnsafeMutableRawPointer(mutating: api)),
        mpv_render_param(),
      ]
      return media_kit_mpv_render_context_create(&renderContext, handle, &params)
    }
    guard status >= 0, renderContext != nil else {
      NSLog("TextureSW: renderer creation failed (%d)", status)
      return
    }
    media_kit_mpv_render_context_set_update_callback(
      renderContext,
      { ctx in
        guard let ctx = ctx else { return }
        Unmanaged<TextureSW>.fromOpaque(ctx).takeUnretainedValue().updateCallback()
      },
      Unmanaged.passUnretained(self).toOpaque()
    )
  }

  private func disposeMPV() {
    guard let renderContext = renderContext else { return }
    media_kit_mpv_render_context_set_update_callback(renderContext, nil, nil)
    media_kit_mpv_render_context_free(renderContext)
    self.renderContext = nil
  }

  public func resize(_ size: CGSize) {
    if size.width == 0 || size.height == 0 {
      return
    }

    NSLog("TextureSW: resize: \(size.width)x\(size.height)")
    createPixelBuffer(size)
  }

  private func createPixelBuffer(_ size: CGSize) {
    disposePixelBuffer()

    let surfaces = (0..<3).compactMap { _ in TextureSWContext(size: size) }
    guard surfaces.count == 3 else {
      NSLog("TextureSW: pixel buffer allocation failed")
      return
    }
    textureContexts.reinit(objects: surfaces)
  }

  private func disposePixelBuffer() {
    textureContexts.reinit(objects: [], skipCheckArgs: true)
  }

  public func render(_ size: CGSize) {
    guard let renderContext = renderContext, let surface = textureContexts.nextAvailable()
    else { return }
    let pixelBuffer = surface.pixelBuffer
    guard CVPixelBufferLockBaseAddress(pixelBuffer, []) == kCVReturnSuccess else {
      textureContexts.recycle(surface)
      return
    }
    let status = writeFrame(renderContext, pixelBuffer)
    CVPixelBufferUnlockBaseAddress(pixelBuffer, [])
    if status >= 0 {
      textureContexts.pushAsReady(surface)
    } else {
      textureContexts.recycle(surface)
    }
  }

  private func writeFrame(_ renderContext: OpaquePointer, _ pixelBuffer: CVPixelBuffer) -> CInt {
    guard let buffer = CVPixelBufferGetBaseAddress(pixelBuffer) else { return -1 }
    var dimensions = [Int32(CVPixelBufferGetWidth(pixelBuffer)), Int32(CVPixelBufferGetHeight(pixelBuffer))]
    var pitch = CVPixelBufferGetBytesPerRow(pixelBuffer)
    return dimensions.withUnsafeMutableBytes { data in
      "bgr0".withCString { format in
        withUnsafeMutablePointer(to: &pitch) { pitchPtr in
          var params = [
            mpv_render_param(type: MPV_RENDER_PARAM_SW_SIZE, data: data.baseAddress),
            mpv_render_param(type: MPV_RENDER_PARAM_SW_FORMAT, data: UnsafeMutableRawPointer(mutating: format)),
            mpv_render_param(type: MPV_RENDER_PARAM_SW_STRIDE, data: pitchPtr),
            mpv_render_param(type: MPV_RENDER_PARAM_SW_POINTER, data: buffer),
            mpv_render_param(),
          ]
          return media_kit_mpv_render_context_render(renderContext, &params)
        }
      }
    }
  }
}
