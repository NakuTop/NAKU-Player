import AVFoundation
import Foundation
import Metal
import FlutterMacOS

final class TestRegistry: NSObject, FlutterTextureRegistry {
  var texture: FlutterTexture?
  var frames = 0
  var lastWidth = 0

  func register(_ texture: FlutterTexture) -> Int64 {
    precondition(Thread.isMainThread && self.texture == nil)
    self.texture = texture
    return 17
  }

  func unregisterTexture(_ textureId: Int64) {
    precondition(Thread.isMainThread && textureId == 17 && texture != nil)
    texture = nil
  }

  func textureFrameAvailable(_ textureId: Int64) {
    precondition(Thread.isMainThread && textureId == 17)
    let buffer = texture!.copyPixelBuffer()!.takeRetainedValue()
    lastWidth = CVPixelBufferGetWidth(buffer)
    frames += 1
  }
}

@main
struct MacOSVideoTest {
  static let size = CGSize(width: 3840, height: 2160)

  // Test a burst during rendering and a second burst after a control job.
  static func testQueue() {
    let worker = Worker()
    defer { worker.cancel() }
    let blocked = DispatchSemaphore(value: 0)
    let entered = DispatchSemaphore(value: 0)
    let done = DispatchSemaphore(value: 0)
    var events = [Int]()
    worker.enqueue(frame: true) {
      events.append(0)
      entered.signal()
      blocked.wait()
    }
    precondition(entered.wait(timeout: .now() + 3) == .success)
    for _ in 0..<1000 { worker.enqueue(frame: true) { events.append(1) } }
    worker.enqueue { events.append(2) }
    for _ in 0..<1000 { worker.enqueue(frame: true) { events.append(3) } }
    worker.enqueue { done.signal() }
    blocked.signal()
    precondition(done.wait(timeout: .now() + 3) == .success)
    precondition(events == [0, 1, 2, 3])
    print("Redraw coalescing preserved in-flight and control boundaries")
  }

  static func makeVideo() throws {
    let file = URL(fileURLWithPath: "fixture.mov")
    let writer = try AVAssetWriter(outputURL: file, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.hevc,
      AVVideoWidthKey: Int(size.width), AVVideoHeightKey: Int(size.height),
      AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalKey: 12],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input,
      sourcePixelBufferAttributes: nil)
    writer.add(input)
    precondition(writer.startWriting())
    writer.startSession(atSourceTime: .zero)
    // Two seconds, red then green. No network, user files or audio output.
    for color: UInt32 in [0xffff0000, 0xff00ff00] {
      let buffer = TextureSWContext(size: size)!.pixelBuffer
      CVPixelBufferLockBaseAddress(buffer, [])
      let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt32.self)
      base.initialize(repeating: color, count: CVPixelBufferGetBytesPerRow(buffer) * Int(size.height) / 4)
      CVPixelBufferUnlockBaseAddress(buffer, [])
      for i in 0..<24 {
        while !input.isReadyForMoreMediaData { usleep(1000) }
        let time = CMTime(value: Int64(i + (color == 0xffff0000 ? 0 : 24)), timescale: 24)
        precondition(adaptor.append(buffer, withPresentationTime: time))
      }
    }
    input.markAsFinished()
    let done = DispatchSemaphore(value: 0)
    writer.finishWriting { done.signal() }
    precondition(done.wait(timeout: .now() + 10) == .success && writer.status == .completed)
  }

  static func testRender(hardware: Bool) {
    let handle = mpv_create()!
    defer { mpv_terminate_destroy(handle) }
    for (key, value) in ["vo":"libmpv", "hwdec": hardware ? "videotoolbox" : "no",
        "ao":"null", "config":"no", "pause":"yes", "keep-open":"yes"] {
      precondition(media_kit_mpv_set_option_string(handle, key, value) >= 0)
    }
    precondition(mpv_initialize(handle) >= 0)
    let updated = DispatchSemaphore(value: 0)
    let output: ResizableTextureProtocol
    if hardware {
      output = TextureHW(handle: handle) { updated.signal() }!
    } else {
      output = TextureSW(handle: handle) { updated.signal() }
    }
    defer { output.dispose() }
    let device = MTLCreateSystemDefaultDevice()!
    var cache: CVMetalTextureCache?
    precondition(CVMetalTextureCacheCreate(nil, nil, device, nil, &cache) == kCVReturnSuccess)
    func expectChannel(_ index: Int, at targetSize: CGSize) {
      let timeout = Date().addingTimeInterval(6)
      while Date() < timeout {
        guard updated.wait(timeout: .now() + 0.25) == .success else { continue }
        let params = MPVHelpers.getVideoOutParams(handle)
        guard params.dw == 3840, params.dh == 2160 else { continue }
        output.render(targetSize)
        guard let buffer = output.copyPixelBuffer()?.takeRetainedValue() else { continue }
        precondition(CVPixelBufferGetIOSurface(buffer) != nil)
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        precondition(width == Int(targetSize.width) && height == Int(targetSize.height))
        var cvTexture: CVMetalTexture?
        precondition(CVMetalTextureCacheCreateTextureFromImage(nil, cache!, buffer, nil,
          .bgra8Unorm, width, height, 0, &cvTexture) == kCVReturnSuccess)
        let image = CVMetalTextureGetTexture(cvTexture!)!
        var bgra = [UInt8](repeating: 0, count: 4)
        image.getBytes(&bgra, bytesPerRow: 4,
          from: MTLRegionMake2D(width / 2, height / 2, 1, 1), mipmapLevel: 0)
        if bgra[index] > 180 && bgra[index == 1 ? 2 : 1] < 80 {
          precondition(bgra[3] == 255)
          return
        }
      }
      fatalError("No expected video pixels for channel \(index), hardware=\(hardware)")
    }
    output.resize(size)
    precondition(output.copyPixelBuffer() == nil)
    precondition(mpv_command_string(handle, "loadfile fixture.mov") >= 0)
    expectChannel(2, at: size)
    let hw = mpv_get_property_string(handle, "hwdec-current")!
    let decoder = String(cString: hw)
    mpv_free(hw)
    precondition(decoder == (hardware ? "videotoolbox" : "no"))
    print("Decoder: \(decoder)")
    let half = CGSize(width: 1920, height: 1080)
    output.resize(half)
    precondition(output.copyPixelBuffer() == nil)
    precondition(mpv_command_string(handle, "seek 1.5 absolute+exact") >= 0)
    expectChannel(1, at: half)
    print("HEVC 3840×2160 first frame, resize, seek and Metal readback passed (GL=\(hardware))")
  }

  static func testPresentation() {
    let handle = mpv_create()!
    defer { mpv_terminate_destroy(handle) }
    for (key, value) in ["vo":"libmpv", "hwdec":"videotoolbox", "ao":"null",
                         "config":"no", "keep-open":"yes"] {
      precondition(media_kit_mpv_set_option_string(handle, key, value) >= 0)
    }
    precondition(mpv_initialize(handle) >= 0)
    let registry = TestRegistry()
    var sizes = [CGSize]()
    let output = VideoOutput(handle: Int64(Int(bitPattern: handle)),
      configuration: VideoOutputConfiguration(width: 192, height: 108, enableHardwareAcceleration: true),
      registry: registry) { id, size in
        precondition(id == 17 && Thread.isMainThread)
        sizes.append(size)
      }
    func pump(until ready: () -> Bool) {
      let timeout = Date().addingTimeInterval(5)
      while !ready(), Date() < timeout {
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
      }
      precondition(ready())
    }
    pump { registry.texture != nil }
    precondition(sizes == [.zero] && registry.frames == 0)
    precondition(mpv_command_string(handle, "loadfile fixture.mov") >= 0)
    pump { registry.frames >= 2 }
    let initial = registry.frames
    // Block the platform thread. The render worker must continue presenting
    // changing IOSurfaces, not wait on an outstanding Flutter notification.
    var surfaces = Set<ObjectIdentifier>()
    for _ in 0..<40 {
      if let pixel = registry.texture?.copyPixelBuffer()?.takeRetainedValue() {
        surfaces.insert(ObjectIdentifier(pixel))
      }
      usleep(10_000)
    }
    precondition(surfaces.count == 3 && registry.frames == initial)
    pump { registry.frames > initial }
    precondition(sizes == [.zero, CGSize(width: 192, height: 108)])
    precondition(registry.lastWidth == 192)
    precondition(mpv_command_string(handle, "set pause yes") >= 0)
    output.setSize(width: 160, height: 90)
    pump { registry.lastWidth == 160 }
    precondition(sizes.last == CGSize(width: 160, height: 90))
    var snapshot: Data?
    output.previewImage { snapshot = $0 }
    pump { snapshot != nil }
    precondition(snapshot!.prefix(2) == Data([0xff, 0xd8]))
    var finished = false
    output.dispose { finished = true }
    pump { finished }
    precondition(registry.texture == nil)
    print("Flutter registry presentation, blocked UI, three-buffer reuse, paused resize, preview and disposal passed")
  }

  static func main() throws {
    testQueue()
    try makeVideo()
    precondition(media_kit_mpv_initialize(CommandLine.arguments[1]) == 0)
    testRender(hardware: true)
    testRender(hardware: false)
    testPresentation()
  }
}
