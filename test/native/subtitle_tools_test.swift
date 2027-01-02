import Cocoa
import Vision

func check(_ valid: Bool, _ message: String) {
  if !valid { fputs("FAIL: \(message)\n", stderr); exit(1) }
}

let args = CommandLine.arguments
check(args.count == 4, "expected PCM, cue metadata and output paths")
let pcm = try Data(contentsOf: URL(fileURLWithPath: args[1]))
let speech = try NakuSubtitleTools.voiceActivity(pcm)
check(speech.count == pcm.count / 640, "20ms VAD clock")
check(speech.contains(1) && speech.contains(0), "speech and silence both detected")
let silence = try NakuSubtitleTools.voiceActivity(Data(repeating: 0, count: 640 * 300))
check(!silence.contains(1), "silence is never dialogue")
func picture(_ text: String) -> Data {
  let image = NSImage(size: NSSize(width: 1280, height: 720))
  image.lockFocus()
  NSColor.black.setFill(); NSRect(x: 0, y: 0, width: 1280, height: 720).fill()
  let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 44), .foregroundColor: NSColor.white]
  (text as NSString).draw(at: NSPoint(x: 310, y: 65), withAttributes: attrs)
  image.unlockFocus()
  let bitmap = NSBitmapImageRep(data: image.tiffRepresentation!)!
  return bitmap.representation(using: .png, properties: [:])!
}
check(try NakuSubtitleTools.hasChineseCaption(picture("这是自写的中文字幕")), "Chinese picture subtitles detected")
check(try !NakuSubtitleTools.hasChineseCaption(picture("高清")), "a short watermark is not dialogue")
check(try !NakuSubtitleTools.hasChineseCaption(picture("A long English caption")), "English is not Chinese")
check(try !NakuSubtitleTools.hasChineseCaption(picture("")), "blank image has no subtitles")
var metadata = try JSONSerialization.jsonObject(with: Data(contentsOf: URL(fileURLWithPath: args[2]))) as! [String: Any]
metadata["speech"] = [UInt8](speech)
try JSONSerialization.data(withJSONObject: metadata).write(to: URL(fileURLWithPath: args[3]))
print("Native WebRTC VAD and Vision OCR passed; \(speech.count) frames, \(speech.filter { $0 == 1 }.count) voiced")

func band(_ line: String, _ second: String = "", x: CGFloat? = nil) throws -> [String: Any]? {
  let pixels = NSMutableData(length: 1280 * 240)!
  let bitmap = CGContext(data: pixels.mutableBytes, width: 1280, height: 240,
                         bitsPerComponent: 8, bytesPerRow: 1280,
                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
  NSGraphicsContext.saveGraphicsState()
  NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
  for (text, size, y) in [(line, CGFloat(36), CGFloat(65)), (second, 25, 24)] {
    let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.white]
    let center = (1280 - (text as NSString).size(withAttributes: attrs).width) / 2
    (text as NSString).draw(at: NSPoint(x: x ?? center, y: y), withAttributes: attrs)
  }
  NSGraphicsContext.restoreGraphicsState()
  return try NakuSubtitleTools.captionBand(pixels as Data, width: 1280, height: 240)
}
let pair = try band("明天清晨我们坐火车出发", "We leave by train tomorrow morning.")
check(pair?["pair"] as? Bool == true, "bilingual pair identified")
check(try band("明天清晨我们坐火车出发")?["id"] as? Int == pair?["id"] as? Int, "same Han cue")
check(try band("山上的积雪还没有融化")?["id"] as? Int != pair?["id"] as? Int, "changed cue")
check(try band("角落的标记", x: 5) == nil, "reject corner text")
check(try band("Tomorrow morning") == nil, "reject English only")
check(try NakuSubtitleTools.captionBand(Data(), width: 1280, height: 240) == nil, "reject truncated frame")
print("Bilingual, watermark and caption identity passed")
