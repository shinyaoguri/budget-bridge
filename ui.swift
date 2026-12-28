import AppKit
import Vision
// ui.swift click|right 文字 [dx dy] : 画面の文字を探して押す
let a = CommandLine.arguments
let p = Process(); p.executableURL = URL(filePath: "/usr/sbin/screencapture"); p.arguments = ["-x", "/tmp/ui.png"]
try! p.run(); p.waitUntilExit()
let img = NSImage(contentsOfFile: "/tmp/ui.png")!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let r = VNRecognizeTextRequest(); r.recognitionLanguages = ["ja-JP", "en-US"]
try! VNImageRequestHandler(cgImage: img).perform([r])
let screen = CGDisplayBounds(CGMainDisplayID())
let found = (r.results ?? []).map { ($0.topCandidates(1)[0].string, $0.boundingBox) }
guard let hit = found.last(where: { $0.0 == a[2] }) ?? found.first(where: { $0.0.contains(a[2]) }) else { print("無い:", a[2], found.map(\.0)); exit(1) }
let dx = a.count > 3 ? Double(a[3])! : 0, dy = a.count > 4 ? Double(a[4])! : 0
let at = CGPoint(x: hit.1.midX * screen.width + dx, y: (1 - hit.1.midY) * screen.height + dy)
print("押す:", hit.0, at)
if a[1] == "scroll" {
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: at, mouseButton: .left)!.post(tap: .cghidEventTap)
    for _ in 0..<5 { usleep(100_000); CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: Int32(a[5])!, wheel2: 0, wheel3: 0)!.post(tap: .cghidEventTap) }
    exit(0)
}
let right = a[1] == "right"
for t: CGEventType in [.mouseMoved, right ? .rightMouseDown : .leftMouseDown, right ? .rightMouseUp : .leftMouseUp] {
    CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: at, mouseButton: right ? .right : .left)!.post(tap: .cghidEventTap)
    usleep(120_000)
}
