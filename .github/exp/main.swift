import AppKit
import CoreText
import ImageIO
import UniformTypeIdentifiers
import Vision
import CoreImage

let pieces: [(String, CGFloat, CGFloat, CGFloat)] = [
  ("領収書", 250, 780, 22), ("架空大学 御中", 50, 730, 12), ("領収番号", 360, 740, 10), ("領収日", 360, 722, 10),
  ("R-0001", 460, 740, 10), ("2026年12月22日", 460, 722, 10),
  ("品名", 50, 600, 10), ("金額", 460, 600, 10), ("架空フィラメント 白 1kg", 50, 580, 10), ("12,800", 460, 580, 10),
  ("小計", 50, 520, 10), ("消費税 (10%)", 50, 502, 10), ("合計", 50, 484, 12),
  ("12,800円", 460, 520, 10), ("1,280円", 460, 502, 10), ("14,080円", 460, 484, 12)]
func paper(_ deg: Double, desk: Bool = true, w: Int = 3000, h: Int = 4000) -> CGImage {
  let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  c.setFillColor(desk ? CGColor(red: 0.45, green: 0.35, blue: 0.25, alpha: 1) : CGColor(gray: 0.95, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: w, height: h))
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


let wanted = ["領収書","領収番号","領収日","R-0001","2026年12月22日","品名","金額","12,800","小計","消費税(10%)","合計","12,800円","1,280円","14,080円"]
let ctx = CIContext()
func rotate(_ i: CGImage, _ d: Double) -> CGImage {
  let c = CIImage(cgImage: i).applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": 1.0]).transformed(by: CGAffineTransform(rotationAngle: d * .pi / 180), highQualityDownsample: true)
  return ctx.createCGImage(c, from: c.extent.integral)!
}
func score(_ i: CGImage) async throws -> (Int, [String]) {
  var r = RecognizeTextRequest(); r.recognitionLevel = .accurate
  r.recognitionLanguages = [.init(identifier: "ja-JP"), .init(identifier: "en-US")]
  let t = try await r.perform(on: i).compactMap { $0.topCandidates(1).first?.string.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace } }
  let miss = wanted.filter { w in !t.contains(w) }
  return (wanted.count - miss.count, t.filter { $0.contains("円") || $0.contains("8") })
}
var tot = (0, 0)
for desk in [true, false] { for k in stride(from: -8.0, through: 8, by: 1) {
  let i = paper(k, desk: desk); let a = try await score(i), b = try await score(rotate(i, -k))
  tot.0 += a.0; tot.1 += b.0
  print("== \(desk) \(k) as-is \(a.0) straightened \(b.0) | \(a.1.joined(separator: " ")) | \(b.1.joined(separator: " "))")
} }
print("== total \(tot) of \(34 * wanted.count)")
