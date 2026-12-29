import BudgetBridgeCore
import CoreGraphics
import CoreImage
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import BudgetBridgeDocuments

/// 架空の領収書を机に置いて撮った写真を、その場で作って読む
@Suite struct PhotoTests {
    private struct Placed {
        let text: String
        let x: CGFloat
        let y: CGFloat
        var size: CGFloat = 10
    }

    /// 見出しと額が離れ、行の間が狭い。傾きを直さないと、隣の行の額と並ぶ
    private static let receipt = [
        Placed(text: "領収書", x: 250, y: 780, size: 22), Placed(text: "架空大学 御中", x: 50, y: 730, size: 12),
        Placed(text: "領収日", x: 360, y: 722), Placed(text: "2026年12月22日", x: 460, y: 722),
        Placed(text: "架空フィラメント 白 1kg", x: 50, y: 580), Placed(text: "12,800", x: 460, y: 580),
        Placed(text: "小計", x: 50, y: 520), Placed(text: "12,800円", x: 460, y: 520),
        Placed(text: "消費税 (10%)", x: 50, y: 502), Placed(text: "1,280円", x: 460, y: 502),
        Placed(text: "合計", x: 50, y: 484, size: 12), Placed(text: "14,080円", x: 460, y: 484, size: 12),
    ]
    private static let priceTag = [
        Placed(text: "特価", x: 60, y: 600, size: 60), Placed(text: "¥1,980", x: 60, y: 450, size: 100),
        Placed(text: "税込 2,178円", x: 60, y: 350, size: 40),
    ]

    /// - Parameters:
    ///   - degrees: 反時計回りの傾き
    ///   - hasEdges: 机と紙の色が違い、縁が見えるか
    private func photo(
        _ pieces: [Placed] = PhotoTests.receipt, tilted degrees: Double = 0, hasEdges: Bool = true,
        size: CGSize = CGSize(width: 3000, height: 4000)
    ) throws -> CGImage {
        let context = try #require(
            CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let paper = CGColor(gray: 0.95, alpha: 1)
        context.setFillColor(hasEdges ? CGColor(red: 0.45, green: 0.35, blue: 0.25, alpha: 1) : paper)
        context.fill(CGRect(origin: .zero, size: size))
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.rotate(by: degrees * .pi / 180)
        let scale = 0.85 * min(size.width, size.height) / 700
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -297.5, y: -421)
        context.setFillColor(paper)
        context.fill(CGRect(x: 0, y: 0, width: 595, height: 842))
        for piece in pieces {
            let font = CTFontCreateWithName("Hiragino Sans" as CFString, piece.size, nil)
            let text = NSAttributedString(
                string: piece.text,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            context.textPosition = CGPoint(x: piece.x, y: piece.y)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        return try #require(context.makeImage())
    }

    /// - Parameter orientation: 写真に書く、向きの情報
    private func encoded(
        _ images: [CGImage], as type: UTType = .jpeg, orientation: CGImagePropertyOrientation = .up
    ) throws -> Data {
        let data = NSMutableData()
        let destination = try #require(
            CGImageDestinationCreateWithData(data, type.identifier as CFString, images.count, nil))
        for image in images {
            CGImageDestinationAddImage(
                destination, image, [kCGImagePropertyOrientation: orientation.rawValue] as CFDictionary)
        }
        try #require(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func expectReceipt(_ data: Data, _ location: SourceLocation = #_sourceLocation) async throws {
        let text = try await DocumentReader.text(of: data)
        #expect(text.source == .photo, sourceLocation: location)
        let facts = DocumentFacts(lines: text.lines)
        #expect(facts.amounts.first == 14080, "読めた文字: \(text.lines)", sourceLocation: location)
        #expect(facts.dates.first?.text == "2026-12-22", "読めた文字: \(text.lines)", sourceLocation: location)
    }

    @Test("JPEG も、iPhone の HEIC も読める", arguments: [UTType.jpeg, .heic, .png])
    func formats(type: UTType) async throws {
        try await expectReceipt(encoded([photo()], as: type))
    }

    @Test("紙の縁が見えれば、傾いていても、見出しと額を同じ行にする", arguments: [-8.0, -3, 3, 8])
    func tilted(degrees: Double) async throws {
        try await expectReceipt(encoded([photo(tilted: degrees)]))
    }

    @Test("紙の縁が見えなくても、文字の並びから傾きを直す", arguments: [-4.0, 3, 5])
    func tiltedWithoutEdges(degrees: Double) async throws {
        try await expectReceipt(encoded([photo(tilted: degrees, hasEdges: false)]))
    }

    @Test("斜めから撮って、奥が狭く写っていても読める")
    func perspective() async throws {
        // 奥行きの傾きは紙の端ほど大きいので、額を下の端へ寄せる
        let flat = try photo(
            Self.receipt.map {
                Placed(text: $0.text, x: $0.x, y: $0.y > 550 ? $0.y : $0.y - 420, size: $0.size)
            },
            tilted: 2)
        let (width, height) = (CGFloat(flat.width), CGFloat(flat.height))
        let seen = CIImage(cgImage: flat).applyingFilter(
            "CIPerspectiveTransform",
            parameters: [
                "inputTopLeft": CIVector(x: width * 0.10, y: height * 0.93),
                "inputTopRight": CIVector(x: width * 0.86, y: height * 0.90),
                "inputBottomLeft": CIVector(x: 0, y: 0),
                "inputBottomRight": CIVector(x: width, y: height * 0.03),
            ])
        let frame = CGRect(x: 0, y: 0, width: width, height: height)
        try await expectReceipt(encoded([#require(CIContext().createCGImage(seen, from: frame))]))
    }

    @Test("横倒しや逆さに写り、向きの情報が合っていなくても読める", arguments: [90.0, 184, 270])
    func sideways(degrees: Double) async throws {
        try await expectReceipt(encoded([photo(tilted: degrees)]))
    }

    @Test("撮ったときの向きの情報に従う")
    func orientation() throws {
        let image = try photo()
        let data = try encoded([image], orientation: .right)
        let read = try #require(Photo.images(in: data, max: 5).first)
        #expect(read.width == 4000 && read.height == 3000)
    }

    @Test("画素の多い写真は縮め、小さい写真は広げない")
    func size() throws {
        let large = try encoded([photo(size: CGSize(width: 6048, height: 8064))])
        #expect(Photo.images(in: large, max: 5).first?.height == 4000)
        let small = try encoded([photo(size: CGSize(width: 600, height: 800))])
        #expect(Photo.images(in: small, max: 5).first?.height == 800)
    }

    @Test("スキャナーの TIFF はページごとに読み、読む数を超えた分は開かない")
    func pages() throws {
        let page = try photo(size: CGSize(width: 300, height: 400))
        #expect(try Photo.images(in: encoded([page, page, page], as: .tiff), max: 2).count == 2)
        #expect(try Photo.images(in: encoded([page], as: .tiff), max: 2).count == 1)
    }

    @Test("値札の写真からは、値も件名の案も出さない")
    func priceTag() async throws {
        let data = try encoded([photo(Self.priceTag)])
        await #expect(throws: DocumentReadError.notDocument) { try await DocumentReader.text(of: data) }
    }

    @Test("文字の無い写真は、書類とみなさない")
    func blank() async throws {
        let data = try encoded([photo([])])
        await #expect(throws: DocumentReadError.notDocument) { try await DocumentReader.text(of: data) }
    }

    // MARK: 計算

    @Test("半分より多くの文字が同じ向きに倒れているときだけ、回す")
    func turning() {
        #expect(Photo.orientation(ofTextAt: []) == nil)
        #expect(Photo.orientation(ofTextAt: [0, 8, -30]) == nil)
        #expect(Photo.orientation(ofTextAt: [90, 94, 0]) == .right)
        #expect(Photo.orientation(ofTextAt: [180, -176, 175]) == .down)
        #expect(Photo.orientation(ofTextAt: [-90, -88]) == .left)
        #expect(Photo.orientation(ofTextAt: [90, 0]) == nil)
    }

    @Test("上と下の縁の傾きが違えば、間の高さは、その間の傾きで揃える")
    func leveling() throws {
        let tilt = try #require(
            Photo.tilt(
                top: (CGPoint(x: 0, y: 1000), CGPoint(x: 1000, y: 1100)),
                bottom: (CGPoint(x: 0, y: 0), CGPoint(x: 1000, y: 0)), center: 500))
        func height(_ x: Double, _ y: Double) -> Double {
            tilt.level(CGRect(x: x - 10, y: y - 5, width: 20, height: 10)).midY
        }
        #expect(abs(height(0, 1000) - height(1000, 1100)) < 0.001)
        #expect(abs(height(0, 500) - height(1000, 550)) < 0.001)
        #expect(abs(height(0, 0) - height(1000, 0)) < 0.001)
        #expect(height(0, 500) < height(0, 1000))
    }

    @Test("画像を回した後も、奥行きで残る傾きを、同じ高さに揃える")
    func levelingAfterTurn() throws {
        let tilt = try #require(
            Photo.tilt(
                top: (CGPoint(x: 0, y: 1000), CGPoint(x: 1000, y: 1100)),
                bottom: (CGPoint(x: 0, y: 0), CGPoint(x: 1000, y: 0)), center: 500))
        let turn = CGAffineTransform(rotationAngle: -0.05)
        let rest = try #require(
            tilt.applying(turn, size: CGSize(width: 1000, height: 1050), center: 520))
        func height(_ x: Double, _ y: Double) -> Double {
            let point = CGPoint(x: x, y: y).applying(turn)
            return rest.level(CGRect(x: point.x - 10, y: point.y - 5, width: 20, height: 10)).midY
        }
        #expect(abs(height(0, 1000) - height(1000, 1100)) < 0.001)
        #expect(abs(height(0, 500) - height(1000, 550)) < 0.001)
        #expect(abs(height(0, 0) - height(1000, 0)) < 0.001)
    }

    @Test("左右や上下が入れ替わった縁は使わない")
    func impossibleEdges() {
        let high = (left: CGPoint(x: 0, y: 1000), right: CGPoint(x: 1000, y: 1000))
        let low = (left: CGPoint(x: 0, y: 0), right: CGPoint(x: 1000, y: 0))
        #expect(Photo.tilt(top: low, bottom: high, center: 500) == nil)
        #expect(Photo.tilt(top: (high.right, high.left), bottom: low, center: 500) == nil)
    }
}
