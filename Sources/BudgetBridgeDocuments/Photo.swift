import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// 書類を撮った写真を、傾きを直しながら読む
enum Photo {
    /// A4 の全体を写した写真で、10 ポイントより小さい文字も読める細かさ。これより大きい写真は縮める
    private static let maxPixels = 4_000

    /// 撮ったときの向きの情報に従って、見える向きにした画像。写真として開けなければ空
    ///
    /// - Parameter max: スキャナーの TIFF のように、何ページもあるときに読む数
    static func images(in data: Data, max: Int) -> [CGImage] {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
            let type = CGImageSourceGetType(source).flatMap({ UTType($0 as String) }),
            type.conforms(to: .image)
        else { return [] }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ]
        // HEIC などに入っている 2 つ目からの画像は、連写やサムネイルで、別のページではない
        let pages =
            type == .tiff
            ? Array(0..<min(CGImageSourceGetCount(source), max)) : [CGImageSourceGetPrimaryImageIndex(source)]
        return pages.compactMap { CGImageSourceCreateThumbnailAtIndex(source, $0, options as CFDictionary) }
    }

    static func lines(in image: CGImage) async throws -> [String] {
        var image = image
        let first = try await DocumentReader.observations(in: image)
        // 机の上の紙を真上から撮ると、向きの情報が合わないことがある
        if let orientation = Self.orientation(ofTextAt: first.map { angle(of: $0, in: image) }),
            let turned = render(CIImage(cgImage: image).oriented(orientation))
        {
            image = turned
        }
        var tilt = await Self.tilt(of: image)
        // 行を揃えるだけでも並びは直るが、まっすぐな画像のほうが、数字の読み違いが少ない
        if let straight = straighten(image, tilt) { (image, tilt) = straight }
        let found = try await DocumentReader.observations(in: image)
        return DocumentReader.rows(
            of: found.compactMap { piece in
                guard let text = piece.topCandidates(1).first?.string else { return nil }
                return (text: text, box: tilt.level(box(of: piece, in: image)))
            })
    }

    // MARK: 向き

    /// 文字の並ぶ向きから、画像を回す向きを決める。回さなくてよければ `nil`
    ///
    /// - Parameter angles: 反時計回りの度数
    static func orientation(ofTextAt angles: [Double]) -> CGImagePropertyOrientation? {
        let turns = angles.map { (Int(($0 / 90).rounded()) + 4) % 4 }
        let counts = (0..<4).map { turn in turns.count { $0 == turn } }
        // 紙の端に縦書きがあるだけなら、回さない
        guard let turn = (1..<4).first(where: { counts[$0] * 2 > turns.count }) else { return nil }
        return [.up, .right, .down, .left][turn]
    }

    private static func render(_ image: CIImage) -> CGImage? {
        CIContext().createCGImage(image, from: image.extent.integral)
    }

    // MARK: 傾き

    /// ほぼ横に伸びる線の傾き。奥行きのある写真では、上と下で傾きが違う
    struct Tilt {
        /// 画像の左右の中央。ここでの高さを、線の高さとする
        var center = 0.0
        /// 高さ `y` を通る線の傾きは `slope + change * y`
        var slope = 0.0
        var change = 0.0

        /// 傾いた線の上に並ぶものを、同じ高さに揃える
        func level(_ box: CGRect) -> CGRect {
            let distance = box.midX - center
            let scale = 1 + change * distance
            guard scale > 0 else { return box }
            let height = (box.midY - slope * distance) / scale
            return box.offsetBy(dx: 0, dy: height - box.midY)
        }

        /// 画像を動かした後の、同じ線の傾き
        func applying(_ transform: CGAffineTransform, size: CGSize, center: Double) -> Tilt? {
            func edge(_ height: Double) -> (left: CGPoint, right: CGPoint) {
                let rise = (slope + change * height) * self.center
                return (
                    CGPoint(x: 0, y: height - rise).applying(transform),
                    CGPoint(x: self.center * 2, y: height + rise).applying(transform)
                )
            }
            return Photo.tilt(top: edge(size.height), bottom: edge(0), center: center)
        }
    }

    /// 紙の縁が分かれば縁から、分からなければ文字の並びから求める
    ///
    /// 認識した文字の角は、8 度くらいまでの傾きを 0 度と返すことが多いので使えない。そのままでは、
    /// 「合計」が隣の行の金額と並び、間違った値になる。
    private static func tilt(of image: CGImage) async -> Tilt {
        if let paper = try? await DetectDocumentSegmentationRequest().perform(on: image),
            paper.confidence >= 0.9,
            let tilt = Self.tilt(
                top: (point(paper.topLeft, in: image), point(paper.topRight, in: image)),
                bottom: (point(paper.bottomLeft, in: image), point(paper.bottomRight, in: image)),
                center: Double(image.width) / 2)
        {
            return tilt
        }
        var request = DetectTextRectanglesRequest()
        request.reportCharacterBoxes = true
        let words = (try? await request.perform(on: image)) ?? []
        let slopes = words.compactMap { word -> Double? in
            // 短い言葉では、字の形の違いが傾きに見える
            guard let boxes = word.characterBoxes, boxes.count >= 5, let first = boxes.first,
                let last = boxes.last
            else { return nil }
            let (start, end) = (middle(of: first, in: image), middle(of: last, in: image))
            return end.x > start.x ? (end.y - start.y) / (end.x - start.x) : nil
        }.sorted()
        return Tilt(
            center: Double(image.width) / 2, slope: slopes.isEmpty ? 0 : slopes[slopes.count / 2])
    }

    /// 紙の上と下の縁から求める
    static func tilt(
        top: (left: CGPoint, right: CGPoint), bottom: (left: CGPoint, right: CGPoint), center: Double
    ) -> Tilt? {
        guard top.left.x < top.right.x, bottom.left.x < bottom.right.x else { return nil }
        func line(_ edge: (left: CGPoint, right: CGPoint)) -> (slope: Double, height: Double) {
            let slope = (edge.right.y - edge.left.y) / (edge.right.x - edge.left.x)
            return (slope, edge.left.y + slope * (center - edge.left.x))
        }
        let (upper, lower) = (line(top), line(bottom))
        guard upper.height > lower.height else { return nil }
        let change = (upper.slope - lower.slope) / (upper.height - lower.height)
        return Tilt(center: center, slope: upper.slope - change * upper.height, change: change)
    }

    /// 傾いた分だけ画像を回す。奥行きで残る傾きは、行を揃えるときに直す
    ///
    /// 回した画像から求め直さない。画像の外側にできる黒い所との境を、紙の縁と取り違える。
    ///
    /// - Returns: ほとんど傾いていなければ `nil`
    private static func straighten(_ image: CGImage, _ tilt: Tilt) -> (CGImage, Tilt)? {
        let size = CGSize(width: image.width, height: image.height)
        let angle = atan(tilt.slope + tilt.change * size.height / 2)
        guard abs(angle) >= 0.5 * .pi / 180 else { return nil }
        let turning = CGAffineTransform(rotationAngle: -angle)
        let frame = CGRect(origin: .zero, size: size).applying(turning).integral
        let moving = turning.concatenating(CGAffineTransform(translationX: -frame.minX, y: -frame.minY))
        guard let rest = tilt.applying(moving, size: size, center: frame.width / 2),
            let turned = render(CIImage(cgImage: image).transformed(by: moving, highQualityDownsample: true))
        else { return nil }
        return (turned, rest)
    }

    // MARK: 位置

    /// 縦と横で縮尺が違うと傾きが変わるので、画素の数で表す
    private static func point(_ point: NormalizedPoint, in image: CGImage) -> CGPoint {
        CGPoint(x: point.x * Double(image.width), y: point.y * Double(image.height))
    }

    private static func middle(of box: RectangleObservation, in image: CGImage) -> CGPoint {
        let (a, b) = (point(box.topLeft, in: image), point(box.bottomRight, in: image))
        return CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
    }

    private static func angle(of text: RecognizedTextObservation, in image: CGImage) -> Double {
        let (left, right) = (point(text.topLeft, in: image), point(text.topRight, in: image))
        return atan2(right.y - left.y, right.x - left.x) * 180 / .pi
    }

    /// 傾いた文字を囲む四角は縦に広がり、隣の行に重なるので、高さは文字の縁の長さにする
    private static func box(of text: RecognizedTextObservation, in image: CGImage) -> CGRect {
        let around = text.boundingBox.cgRect
        let (top, bottom) = (point(text.topLeft, in: image), point(text.bottomLeft, in: image))
        let height = hypot(top.x - bottom.x, top.y - bottom.y)
        return CGRect(
            x: around.minX * Double(image.width), y: around.midY * Double(image.height) - height / 2,
            width: around.width * Double(image.width), height: height)
    }
}
