// 変更の前と後で、画素まで同じ画面を探し、名前を後の unchanged.json に書く。
// PNG には撮った時刻などが入るので、ファイルのままでは比べられない。
//
//   swift compare.swift <前のフォルダ> <後のフォルダ>
import CoreGraphics
import Foundation
import ImageIO

func pixels(_ url: URL) -> (width: Int, height: Int, bytes: [UInt8])? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
        let space = CGColorSpace(name: CGColorSpace.sRGB)
    else { return nil }
    var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
    let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
        guard
            let context = CGContext(
                data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return false }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return true
    }
    return drawn ? (image.width, image.height, bytes) : nil
}

let before = URL(filePath: CommandLine.arguments[1])
let after = URL(filePath: CommandLine.arguments[2])
var unchanged: [String] = []
let files = try FileManager.default.contentsOfDirectory(atPath: after.path).filter { $0.hasSuffix(".png") }.sorted()
for file in files {
    guard let old = pixels(before.appending(path: file)), let new = pixels(after.appending(path: file)) else {
        print("\(file): 前が無い")
        continue
    }
    guard old.width == new.width, old.height == new.height else {
        print("\(file): 大きさが違う")
        continue
    }
    var different = 0
    for start in stride(from: 0, to: new.bytes.count, by: 4)
    where (0..<3).contains(where: { old.bytes[start + $0] != new.bytes[start + $0] }) {
        different += 1
    }
    print("\(file): \(different) 画素が違う")
    if different == 0 { unchanged.append(file) }
}
try JSONEncoder().encode(unchanged).write(to: after.appending(path: "unchanged.json"))
