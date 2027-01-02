import Cocoa
#if canImport(FlutterMacOS)
import FlutterMacOS
#endif
import Vision
import Speech
import AVFoundation
import Translation

/// Never ask the OS to install language models. A batch is valid only when
/// every cue has exactly one reply with its original identifier.
enum NakuCaptionTranslation {
  enum Failure: Error { case input, unavailable, incomplete }

  private static let english = Locale.Language(identifier: "en")
  private static let chinese = Locale.Language(identifier: "zh-Hans")

  static func available() async -> Bool {
    guard #available(macOS 26.0, *) else { return false }
    return await LanguageAvailability().status(from: english, to: chinese) == .installed
  }

  static func translate(_ lines: [String]) async throws -> [String] {
    guard lines.count <= 48 else { throw Failure.input }
    var remaining = 24 * 1024
    for line in lines {
      remaining -= line.utf8.count
      guard remaining >= 0 else { throw Failure.input }
    }
    guard #available(macOS 26.0, *), await available() else {
      throw Failure.unavailable
    }
    var pending = [String: Int]()
    var requests = [TranslationSession.Request]()
    for (index, line) in lines.enumerated() {
      if line.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { continue }
      let id = String(index)
      pending[id] = index
      requests.append(.init(sourceText: line, clientIdentifier: id))
    }
    guard !requests.isEmpty else { return lines }
    try Task.checkCancellation()
    let session = TranslationSession(installedSource: english, target: chinese)
    let replies = try await session.translations(from: requests)
    try Task.checkCancellation()
    var translated = lines
    for reply in replies {
      guard let id = reply.clientIdentifier, let index = pending.removeValue(forKey: id),
            !reply.targetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        throw Failure.incomplete
      }
      translated[index] = reply.targetText
    }
    guard pending.isEmpty else { throw Failure.incomplete }
    return translated
  }
}

/// Works only on decoded media supplied by the player. Never records a microphone
/// or sends audio, frames or dialogue to a remote service.
final class NakuSubtitleTools {
  #if canImport(FlutterMacOS)
  private static var recognitionTasks: [String: Task<Void, Never>] = [:]
  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: "naku/subtitle-tools", binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      if call.method == "canTranslateEnglishCaptions" {
        Task { @MainActor in result(await NakuCaptionTranslation.available()) }
        return
      }
      if call.method == "translateEnglishCaptions" {
        guard let lines = call.arguments as? [String] else {
          result(FlutterError(code: "input", message: "字幕内容无效", details: nil))
          return
        }
        Task { @MainActor in
          do {
            result(try await NakuCaptionTranslation.translate(lines))
          } catch NakuCaptionTranslation.Failure.input {
            result(FlutterError(code: "input", message: "每批字幕最多 48 条、24 KiB", details: nil))
          } catch NakuCaptionTranslation.Failure.unavailable {
            result(FlutterError(code: "unavailable", message: "本机未安装可用的英译简中语言包", details: nil))
          } catch {
            result(FlutterError(code: "translation", message: "本地字幕翻译未完成", details: nil))
          }
        }
        return
      }
      if call.method == "cancelRecognition", let id = call.arguments as? String {
        recognitionTasks.removeValue(forKey: id)?.cancel()
        result(nil); return
      }
      if call.method == "transcribeClip" {
        guard #available(macOS 26.0, *), SpeechTranscriber.isAvailable,
              let args = call.arguments as? [String: Any],
              let pcm = args["pcm"] as? FlutterStandardTypedData,
              pcm.data.count >= 640, pcm.data.count <= 640000,
              let id = args["id"] as? String, id.count <= 100 else {
          result(FlutterError(code: "unavailable", message: "本地文字匹配需要支持语音识别的 macOS 26 或更高版本", details: nil)); return
        }
        recognitionTasks[id]?.cancel()
        recognitionTasks[id] = Task {
          do {
            let words = try await transcribeClip(pcm.data, locale: args["locale"] as? String ?? "en-US")
            try Task.checkCancellation()
            result(words)
          } catch {
            result(FlutterError(code: "recognition", message: "本地对白文字识别未完成", details: nil))
          }
          recognitionTasks.removeValue(forKey: id)
        }
        return
      }
      if call.method == "captionBand" {
        guard let args = call.arguments as? [String: Any],
              let data = (args["pixels"] as? FlutterStandardTypedData)?.data,
              let width = args["width"] as? Int, let height = args["height"] as? Int else {
          result(nil); return
        }
        DispatchQueue.global(qos: .utility).async {
          let mark = try? captionBand(data, width: width, height: height)
          DispatchQueue.main.async { result(mark) }
        }
        return
      }
      guard let args = call.arguments as? FlutterStandardTypedData,
            args.data.count <= 16 * 1024 * 1024 else {
        result(FlutterError(code: "input", message: "分析片段无效或过大", details: nil)); return
      }
      let data = args.data
      DispatchQueue.global(qos: .utility).async {
        do {
          let output: Any
          switch call.method {
          case "voiceActivity": output = FlutterStandardTypedData(bytes: try voiceActivity(data))
          case "hasChineseCaption": output = try hasChineseCaption(data)
          default:
            DispatchQueue.main.async { result(FlutterMethodNotImplemented) }; return
          }
          DispatchQueue.main.async { result(output) }
        } catch {
          DispatchQueue.main.async { result(FlutterError(code: "analysis", message: "本地字幕分析未完成", details: nil)) }
        }
      }
    }
  }

  #endif

  /// On-device, file-only recognition. No microphone or remote speech API.
  @available(macOS 26.0, *)
  static func transcribeClip(_ pcm: Data, locale language: String) async throws -> [[String: Any]] {
    guard SpeechTranscriber.isAvailable,
          let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: language)) else {
      throw NSError(domain: "Speech", code: 1)
    }
    let module = SpeechTranscriber(locale: locale, transcriptionOptions: [],
      reportingOptions: [], attributeOptions: [.audioTimeRange, .transcriptionConfidence])
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) {
      try await request.downloadAndInstall()
    }
    try Task.checkCancellation()
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("naku-dialogue-\(UUID().uuidString).wav")
    defer { try? FileManager.default.removeItem(at: url) }
    let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
    let frames = min(320000, pcm.count / 2)
    let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames))!
    buffer.frameLength = AVAudioFrameCount(frames)
    pcm.withUnsafeBytes { raw in
      for i in 0..<frames {
        let value = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
        buffer.floatChannelData![0][i] = Float(value) / 32768
      }
    }
    do {
      let output = try AVAudioFile(forWriting: url, settings: format.settings)
      try output.write(from: buffer)
    }
    let file = try AVAudioFile(forReading: url)
    let analyzer = SpeechAnalyzer(modules: [module])
    let collector = Task { () throws -> [[String: Any]] in
      var words = [[String: Any]]()
      for try await result in module.results {
        for run in result.text.runs {
          guard let range = run.audioTimeRange else { continue }
          words.append(["text": String(result.text[run.range].characters),
            "start": range.start.seconds, "end": CMTimeRangeGetEnd(range).seconds,
            "confidence": run.transcriptionConfidence ?? 0])
        }
      }
      return words
    }
    return try await withTaskCancellationHandler(operation: {
      do {
        if let end = try await analyzer.analyzeSequence(from: file) {
          try await analyzer.finalizeAndFinish(through: end)
        } else { await analyzer.cancelAndFinishNow() }
        return try await collector.value
      } catch {
        collector.cancel()
        await analyzer.cancelAndFinishNow()
        throw error
      }
    }, onCancel: {
      collector.cancel()
      Task { await analyzer.cancelAndFinishNow() }
    })
  }

  static func voiceActivity(_ data: Data) throws -> Data {
    guard data.count >= 640, let vad = fvad_new() else { throw NSError(domain: "VAD", code: 1) }
    defer { fvad_free(vad) }
    guard fvad_set_sample_rate(vad, 16000) == 0, fvad_set_mode(vad, 2) == 0 else {
      throw NSError(domain: "VAD", code: 2)
    }
    // Copy to aligned storage; method-channel bytes have no Int16 alignment guarantee.
    var samples = [Int16](repeating: 0, count: data.count / 2)
    _ = samples.withUnsafeMutableBytes { data.copyBytes(to: $0) }
    var output = Data(capacity: samples.count / 320)
    samples.withUnsafeBufferPointer { buffer in
      for start in stride(from: 0, through: samples.count - 320, by: 320) {
        output.append(fvad_process(vad, buffer.baseAddress! + start, 320) == 1 ? 1 : 0)
      }
    }
    return output
  }

  static func hasChineseCaption(_ data: Data) throws -> Bool {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
    request.usesLanguageCorrection = false
    // Bottom 45% only; ignore logos and most titles.
    request.regionOfInterest = CGRect(x: 0.08, y: 0.02, width: 0.84, height: 0.43)
    try VNImageRequestHandler(data: data).perform([request])
    return (request.results ?? []).contains { observation in
      guard let text = observation.topCandidates(1).first else { return false }
      let line = text.string.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }
      let chinese = line.filter { (0x3400...0x9FFF).contains(Int($0.value)) }.count
      if text.confidence >= 0.65 { return chinese >= 3 }
      // Vision occasionally scores an otherwise intact line at 0.5 when
      // it missed a single glyph. Only accept a long, predominantly Han
      // line in the centre of the subtitle strip at this lower confidence.
      let rect = observation.boundingBox
      return text.confidence >= 0.5 && chinese >= 6 && chinese * 4 >= line.count * 3
        && (0.30...0.70).contains(rect.midX) && rect.width >= 0.16
        && rect.width >= rect.height * 1.8
    }
  }

  // Input contains only the lower third of a video-only frame. Keep OCR
  // entirely on device and return a process-local hash, never dialogue.
  static func captionBand(_ bytes: Data, width: Int, height: Int) throws -> [String: Any]? {
    guard (160...1440).contains(width), (36...1440).contains(height),
          bytes.count == width * height, bytes.count <= 1024 * 1024,
          let source = CGDataProvider(data: bytes as CFData),
          let image = CGImage(width: width, height: height, bitsPerComponent: 8,
                              bitsPerPixel: 8, bytesPerRow: width,
                              space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [],
                              provider: source, decode: nil, shouldInterpolate: false,
                              intent: .defaultIntent) else { return nil }
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = false
    try VNImageRequestHandler(cgImage: image).perform([request])
    let rows = (request.results ?? []).compactMap { observation -> (CGRect, String, Float)? in
      let rect = observation.boundingBox
      guard (0.29...0.71).contains(rect.midX), (0.03...0.33).contains(rect.height),
            rect.width >= rect.height * CGFloat(height) / CGFloat(width) * 1.5,
            let text = observation.topCandidates(1).first, text.confidence >= 0.5 else { return nil }
      return (rect, text.string, text.confidence)
    }
    for (rect, text, confidence) in rows.sorted(by: { $0.0.midY < $1.0.midY }) {
      let chinese = text.unicodeScalars.filter { (0x3400...0x9FFF).contains(Int($0.value)) }
      guard chinese.count >= (confidence >= 0.65 ? 3 : 6) else { continue }
      let paired = rows.contains { below, line, _ in
        let gap = rect.midY - below.midY
        return gap >= rect.height * 0.55 && gap <= rect.height * 2.4 &&
          abs(rect.midX - below.midX) < 0.16 &&
          line.unicodeScalars.filter { (65...90).contains($0.value) || (97...122).contains($0.value) }.count >= 3
      }
      return ["id": String(chinese).hashValue, "y": Double(rect.midY), "pair": paired]
    }
    return nil
  }
}
