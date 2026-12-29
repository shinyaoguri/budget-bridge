import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers
import Vision

let pieces: [(String, CGFloat, CGFloat, CGFloat)] = [
  ("領収書", 250, 780, 22), ("架空大学 御中", 50, 730, 12), ("領収番号", 360, 740, 10), ("領収日", 360, 722, 10),
  ("R-0001", 460, 740, 10), ("2026年12月22日", 460, 722, 10),
  ("品名", 50, 600, 10), ("金額", 460, 600, 10), ("架空フィラメント 白 1kg", 50, 580, 10), ("12,800", 460, 580, 10),
  ("小計", 50, 520, 10), ("消費税 (10%)", 50, 502, 10), ("合計", 50, 484, 12),
  ("12,800円", 460, 520, 10), ("1,280円", 460, 502, 10), ("14,080円", 460, 484, 12)]
func paper(_ deg: Double, w: Int = 3000, h: Int = 4000) -> CGImage {
  let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  c.setFillColor(CGColor(red: 0.45, green: 0.35, blue: 0.25, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
  c.translateBy(x: CGFloat(w)/2, y: CGFloat(h)/2); c.rotate(by: deg * .pi / 180); 
  let s = 0.85 * CGFloat(min(w,h)) / 700; c.scaleBy(x: s, y: s); c.translateBy(x: -297.5, y: -421)
  c.setFillColor(CGColor(gray: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 595, height: 842)); c.setFillColor(CGColor(gray: 0.1, alpha: 1))
  for p in pieces {
    let f = CTFontCreateWithName("Hiragino Sans" as CFString, p.3, nil)
    c.textPosition = CGPoint(x: p.1, y: p.2)
    CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: p.0, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): f, NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0.1, alpha: 1)])), c)
  }
  return c.makeImage()!
}
func encode(_ i: CGImage, _ t: UTType, _ o: Int) -> Data? {
  let d = NSMutableData(); guard let k = CGImageDestinationCreateWithData(d, t.identifier as CFString, 1, nil) else { return nil }
  CGImageDestinationAddImage(k, i, [kCGImagePropertyOrientation: o] as CFDictionary)
  return CGImageDestinationFinalize(k) ? d as Data : nil
}
func read(_ i: CGImage) async throws {
  var r = RecognizeTextRequest(); r.recognitionLevel = .accurate
  r.recognitionLanguages = [.init(identifier: "ja-JP"), .init(identifier: "en-US")]
  let clock = ContinuousClock(); let s = clock.now
  for o in try await r.perform(on: i) {
    let W = CGFloat(i.width), H = CGFloat(i.height)
    let a = atan2((o.topRight.y - o.topLeft.y) * H, (o.topRight.x - o.topLeft.x) * W) * 180 / .pi
    let b = o.boundingBox.cgRect
    print("  \(o.topCandidates(1).first?.string ?? "-") conf=\(o.confidence) angle=\(String(format: "%.1f", a)) box=\(Int(b.minX*W)),\(Int(b.minY*H)),\(Int(b.width*W)),\(Int(b.height*H))")
  }
  print("  time \(clock.now - s)")
}
for d in [0.0, 3, 8, 15, 30, 90, 180, 270] { print("== angle \(d)"); try await read(paper(d)) }
for t in [UTType.jpeg, .heic] { for o in [1, 6] {
  guard let d = encode(paper(0), t, o) else { print("encode failed \(t)"); continue }
  let n = NSImage(data: d); let s = CGImageSourceCreateWithData(d as CFData, nil)!
  let th = CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 2000] as CFDictionary)
  print("== \(t) orient \(o) NSImage \(n?.size as Any) thumb \(th?.width ?? 0)x\(th?.height ?? 0) count \(CGImageSourceGetCount(s))")
} }
for t in ["PDF ではない", ""] { let s = CGImageSourceCreateWithData(Data(t.utf8) as CFData, nil); print("broken", s.map { CGImageSourceGetCount($0) } as Any, s.flatMap { CGImageSourceGetType($0) } as Any) }
