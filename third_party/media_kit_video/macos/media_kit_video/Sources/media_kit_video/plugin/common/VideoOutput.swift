import CoreGraphics
import CoreImage
import CoreVideo
import Foundation

#if canImport(Flutter)
  import Flutter
#elseif canImport(FlutterMacOS)
  import FlutterMacOS
#endif

// This class creates and manipulates the different types of FlutterTexture,
// handles resizing, rendering calls, and notify Flutter when a new frame is
// available to render.
//
// To improve the user experience, a worker is used to execute heavy tasks on a
// dedicated thread.
public class VideoOutput: NSObject {
  // Will be called on the main thread
  public typealias TextureUpdateCallback = (Int64, CGSize) -> Void

  private static let isSimulator: Bool = {
    let isSim: Bool
    #if targetEnvironment(simulator)
      isSim = true
    #else
      isSim = false
    #endif
    return isSim
  }()

  private let handle: OpaquePointer
  private let enableHardwareAcceleration: Bool
  private let registry: FlutterTextureRegistry
  private let textureUpdateCallback: TextureUpdateCallback
  private let worker: Worker = .init()
  private var width: Int64?
  private var height: Int64?
  private var texture: ResizableTextureProtocol!
  private var textureId: Int64 = -1
  private var publishedSize: CGSize = .zero // render worker
  private var announcedSize: CGSize = .zero // platform thread
  private let presentationLock = NSLock()
  private var pendingSize: CGSize?
  private var presentationScheduled = false
  private var currentSize: CGSize = CGSize.zero
  private var disposed: Bool = false

  init(
    handle: Int64,
    configuration: VideoOutputConfiguration,
    registry: FlutterTextureRegistry,
    textureUpdateCallback: @escaping TextureUpdateCallback
  ) {
    let handle = OpaquePointer(bitPattern: Int(handle))
    assert(handle != nil, "handle casting")

    self.handle = handle!
    width = configuration.width
    height = configuration.height
    enableHardwareAcceleration = configuration.enableHardwareAcceleration
    self.registry = registry
    self.textureUpdateCallback = textureUpdateCallback

    super.init()

    worker.enqueue {
      self._init()
    }
  }

  deinit {
    worker.cancel()

    disposed = true
    disposeTextureId()
  }

  // Expose only the tiny, already rendered preview texture. The main player
  // never copies a full-resolution image or changes its render state.
  private static let previewImageContext = CIContext(options: [.useSoftwareRenderer: true])

  func previewImage(completion: @escaping (Data?) -> Void) {
    worker.enqueue {
      guard !self.disposed else {
        DispatchQueue.main.async { completion(nil) }
        return
      }
      var data: Data?
      let params = MPVHelpers.getVideoOutParams(self.handle)
      if let width = self.width, width <= 256,
        let height = self.height, height <= 160,
        params.dw > 0, params.dh > 0,
        self.publishedSize.width > 0,
        let unmanaged = self.texture?.copyPixelBuffer() {
        let image = CIImage(cvPixelBuffer: unmanaged.takeRetainedValue())
        if let space = CGColorSpace(name: CGColorSpace.sRGB) {
          data = Self.previewImageContext.jpegRepresentation(of: image, colorSpace: space)
        }
      }
      DispatchQueue.main.async { completion(data) }
    }
  }

  public func setSize(width: Int64?, height: Int64?) {
    worker.enqueue {
      guard !self.disposed else { return }
      guard self.width != width || self.height != height else { return }
      self.width = width
      self.height = height
      // A paused player may never request another frame on its own.
      if self.currentSize != .zero { self._updateCallback() }
    }
  }

  public func dispose(completion: @escaping () -> Void) {
    // Drain rendering on its worker without blocking the platform thread,
    // which pending render jobs may still need for texture notifications.
    worker.enqueue {
      self.disposed = true
      self.cancelPresentation()
      self.texture?.dispose()
      self.disposeTextureId {
        self.worker.cancel()
        completion()
      }
    }
  }

  private func _init() {
    let enableHardwareAcceleration =
      VideoOutput.isSimulator ? false : enableHardwareAcceleration

    NSLog(
      "VideoOutput: enableHardwareAcceleration: \(enableHardwareAcceleration)"
    )

    if VideoOutput.isSimulator {
      NSLog(
        "VideoOutput: warning: hardware rendering is disabled in the iOS simulator, due to an incompatibility with OpenGL ES"
      )
    }

    let update: () -> Void = { [weak self] in
      self?.updateCallback()
    }
    var hardwareTexture: ResizableTextureProtocol?
    if enableHardwareAcceleration {
      hardwareTexture = TextureHW(
        handle: handle,
        updateCallback: update
      )
    }
    if let hardwareTexture = hardwareTexture {
      texture = SafeResizableTexture(hardwareTexture)
    } else {
      if enableHardwareAcceleration {
        NSLog("VideoOutput: hardware rendering unavailable; using software rendering")
      }
      texture = SafeResizableTexture(
        TextureSW(
          handle: handle,
          updateCallback: update
        )
      )
    }

    DispatchQueue.main.sync { [weak self]() in
      guard let that = self else {
        return
      }
      that.registerTextureId()
    }
  }

  // Must be run on the main thread
  private func registerTextureId() {
    // Textures must be registered on the platform thread.
    textureId = registry.register(texture)
    // textureUpdateCallback must run on the main thread
    textureUpdateCallback(textureId, CGSize(width: 0, height: 0))
  }

  private func cancelPresentation() {
    presentationLock.lock()
    pendingSize = nil
    presentationLock.unlock()
  }

  private func disposeTextureId(completion: @escaping () -> Void = {}) {
    cancelPresentation()
    let registry_ = self.registry
    let textureId_ = self.textureId
    textureId = -1
    DispatchQueue.main.async {
      // Textures must be unregistered on the platform thread
      if textureId_ >= 0 {
        registry_.unregisterTexture(textureId_)
      }
      completion()
    }
  }

  public func updateCallback() {
    worker.enqueue(frame: true) {
      self._updateCallback()
    }
  }

  private func _updateCallback() {
    guard !disposed else { return }
    let size = videoSize

    guard size.width > 0, size.height > 0 else { return }

    if currentSize != size {
      cancelPresentation()
      currentSize = size
      texture.resize(size)
      publishedSize = .zero
    }

    if disposed {
      return
    }

    texture.render(size)
    // A positive resize completes Flutter's first-frame future. Publish the
    // size only once this texture can supply a pixel buffer at that size.
    if publishedSize != size {
      guard let buffer = texture.copyPixelBuffer() else { return }
      buffer.release()
      publishedSize = size
    }
    present(size)
  }

  // Keep at most one announcement pending. A stalled UI (e.g. live window
  // resize) must not stall mpv or leave a backlog of stale notifications.
  private func present(_ size: CGSize) {
    let id = textureId
    guard id >= 0 else { return }
    presentationLock.lock()
    let shouldSchedule = !presentationScheduled
    presentationScheduled = true
    pendingSize = size
    presentationLock.unlock()
    guard shouldSchedule else { return }
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.presentationLock.lock()
      let latest = self.pendingSize
      self.pendingSize = nil
      self.presentationScheduled = false
      self.presentationLock.unlock()
      guard let latest = latest else { return }
      if self.announcedSize != latest {
        self.announcedSize = latest
        self.textureUpdateCallback(id, latest)
      }
      self.registry.textureFrameAvailable(id)
    }
  }

  private var videoSize: CGSize {
    let params = MPVHelpers.getVideoOutParams(handle)
    guard params.dw > 0, params.dh > 0 else { return .zero }
    let sideways = params.rotate % 180 != 0
    return CGSize(
      width: Double(width ?? (sideways ? params.dh : params.dw)),
      height: Double(height ?? (sideways ? params.dw : params.dh))
    )
  }
}
