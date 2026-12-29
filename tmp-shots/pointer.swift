// 画面の操作。アプリの中の文字は System Events から探せないので、画面を撮って文字を読み、そこを押す。
//
//   pointer click <文字>   文字を含む所のうち、いちばん左を押す
//   pointer park           重なった部品の色が変わらないよう、マウスをメニューバーへどける
import AppKit
import Vision

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func post(_ type: CGEventType, at point: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?
        .post(tap: .cghidEventTap)
    usleep(120_000)
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "park":
    post(.mouseMoved, at: CGPoint(x: 600, y: 10))
case "at":
    let point = CGPoint(x: Double(arguments[1])!, y: Double(arguments[2])!)
    for type: CGEventType in [.mouseMoved, .leftMouseDown, .leftMouseUp] { post(type, at: point) }
case "click" where arguments.count == 2:
    let file = FileManager.default.temporaryDirectory.appending(path: "pointer-\(getpid()).png")
    defer { try? FileManager.default.removeItem(at: file) }
    let capture = Process()
    capture.executableURL = URL(filePath: "/usr/sbin/screencapture")
    capture.arguments = ["-x", file.path]
    try capture.run()
    capture.waitUntilExit()
    let request = VNRecognizeTextRequest()
    request.recognitionLanguages = ["ja-JP", "en-US"]
    try VNImageRequestHandler(url: file).perform([request])
    let found = (request.results ?? []).compactMap { result in
        result.topCandidates(1).first.map { (text: $0.string, box: result.boundingBox) }
    }
    let hits = found.filter { $0.text.contains(arguments[1]) }
    guard let hit = hits.min(by: { $0.box.midX < $1.box.midX }) else {
        fail("「\(arguments[1])」が画面に無い: \(found.map(\.text))")
    }
    let screen = CGDisplayBounds(CGMainDisplayID())
    let point = CGPoint(x: hit.box.midX * screen.width, y: (1 - hit.box.midY) * screen.height)
    for type: CGEventType in [.mouseMoved, .leftMouseDown, .leftMouseUp] { post(type, at: point) }
default:
    fail("使い方: pointer click <文字> | pointer park")
}
