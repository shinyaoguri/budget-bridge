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

func deg(_ a: CGPoint, _ b: CGPoint) -> Double { atan2(b.y - a.y, b.x - a.x) * 180 / .pi }
func f(_ x: Double) -> String { String(format: "%.1f", x) }
func warp(_ i: CGImage) -> CGImage {
  let W = CGFloat(i.width), H = CGFloat(i.height)
  let o = CIImage(cgImage: i).applyingFilter("CIPerspectiveTransform", parameters: [
    "inputTopLeft": CIVector(x: W*0.10, y: H*0.93), "inputTopRight": CIVector(x: W*0.86, y: H*0.90),
    "inputBottomLeft": CIVector(x: 0, y: 0), "inputBottomRight": CIVector(x: W, y: H*0.03)])
  return CIContext().createCGImage(o, from: CGRect(x: 0, y: 0, width: W, height: H))!
}
func probe(_ i: CGImage) async throws {
  let W = CGFloat(i.width), H = CGFloat(i.height)
  func P(_ p: NormalizedPoint) -> CGPoint { CGPoint(x: p.x * W, y: p.y * H) }
  if let q = try await DetectDocumentSegmentationRequest().perform(on: i) {
    print("  quad conf=\(q.confidence) top=\(f(deg(P(q.topLeft), P(q.topRight)))) bottom=\(f(deg(P(q.bottomLeft), P(q.bottomRight)))) left=\(f(deg(P(q.bottomLeft), P(q.topLeft)))) tl=\(P(q.topLeft)) br=\(P(q.bottomRight))")
  } else { print("  quad none") }
  var r = RecognizeTextRequest(); r.recognitionLevel = .accurate
  r.recognitionLanguages = [.init(identifier: "ja-JP"), .init(identifier: "en-US")]
  var out: [String] = []
  for o in try await r.perform(on: i) {
    guard let t = o.topCandidates(1).first, t.string.count >= 5 else { continue }
    let s = t.string
    let a = t.boundingBox(for: s.startIndex..<s.index(after: s.startIndex)), b = t.boundingBox(for: s.index(before: s.endIndex)..<s.endIndex)
    var x = "-"
    if let a, let b { let ca = a.boundingBox.cgRect, cb = b.boundingBox.cgRect
      x = f(deg(CGPoint(x: ca.midX*W, y: ca.midY*H), CGPoint(x: cb.midX*W, y: cb.midY*H))) }
    out.append("\(s.prefix(6)):\(f(deg(P(o.topLeft), P(o.topRight))))/\(x)")
  }
  print("  text(corner/char) " + out.joined(separator: " "))
  var d = DetectTextRectanglesRequest(); d.reportCharacterBoxes = true
  var o2: [String] = []
  for o in try await d.perform(on: i) {
    guard let c = o.characterBoxes, c.count >= 5, let a = c.first, let b = c.last else { continue }
    func mid(_ r: RectangleObservation) -> CGPoint { CGPoint(x: (P(r.topLeft).x + P(r.bottomRight).x)/2, y: (P(r.topLeft).y + P(r.bottomRight).y)/2) }
    o2.append("\(c.count):\(f(deg(mid(a), mid(b))))")
  }
  print("  rects " + o2.joined(separator: " "))
}
for desk in [true, false] { for d in [0.0, 1, 2, 3, 5, 8, -4, 94, 184] { print("== desk \(desk) angle \(d)"); try await probe(paper(d, desk: desk)) } }
for desk in [true, false] { print("== warp \(desk)"); try await probe(warp(paper(2, desk: desk))) }
