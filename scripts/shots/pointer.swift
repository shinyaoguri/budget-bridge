// 画面の操作。アプリの中の文字は System Events から探せないので、画面を撮って文字を読み、そこを押す。
//
//   pointer click <文字> [幅]   文字を含む所のうち、いちばん左を押す。幅を渡すと、その文字の右端から右へずらして押す
//   pointer menu <文字>         文字を含む所のうち、いちばん左を右クリックする
//   pointer scroll <文字>       文字を含む所のうち、いちばん左にマウスを置き、下の端まで送る
//   pointer park                重なった部品の色が変わらないよう、マウスをメニューバーへどける
import AppKit
import Vision

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

func post(_ type: CGEventType, at point: CGPoint, button: CGMouseButton = .left) {
    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button)?
        .post(tap: .cghidEventTap)
    usleep(120_000)
}

let arguments = Array(CommandLine.arguments.dropFirst())
switch arguments.first {
case "park":
    post(.mouseMoved, at: CGPoint(x: 600, y: 10))
case "click" where arguments.count == 2 || arguments.count == 3, "menu" where arguments.count == 2,
    "scroll" where arguments.count == 2:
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
    let offset = arguments.count == 3 ? Double(arguments[2]) : nil
    let x = offset.map { hit.box.maxX * screen.width + $0 } ?? hit.box.midX * screen.width
    let point = CGPoint(x: x, y: (1 - hit.box.midY) * screen.height)
    print("見つけた: \(hit.text) (\(Int(point.x)), \(Int(point.y)))")
    post(.mouseMoved, at: point)
    if arguments[0] == "scroll" {
        for _ in 0..<20 {
            CGEvent(
                scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: -10, wheel2: 0, wheel3: 0)?
                .post(tap: .cghidEventTap)
            usleep(20_000)
        }
    } else if arguments[0] == "menu" {
        for type: CGEventType in [.rightMouseDown, .rightMouseUp] { post(type, at: point, button: .right) }
    } else {
        for type: CGEventType in [.leftMouseDown, .leftMouseUp] { post(type, at: point) }
    }
default:
    fail("使い方: pointer click <文字> [幅] | pointer menu <文字> | pointer scroll <文字> | pointer park")
}
