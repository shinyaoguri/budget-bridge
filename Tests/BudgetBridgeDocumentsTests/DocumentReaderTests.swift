import BudgetBridgeCore
import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing

@testable import BudgetBridgeDocuments

/// 架空の書類を、その場で PDF にして読む
@Suite final class DocumentReaderTests {
    private let folder: URL
    private static let lines = [
        "請求書", "請求日 2026年12月22日", "ご請求金額 14,080円", "Acme PLA フィラメント 白 1kg 4 個",
    ]

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: folder) }

    /// 置く場所を決めた文字。`y` は下からの高さ
    private struct Placed {
        let text: String
        let x: CGFloat
        let y: CGFloat
        var size: CGFloat = 10
    }

    /// 右上に日付、中ほどに明細、右下に合計のある請求書。どちらも、見出しをまとめて先に、値を後に書く
    private static let table = [
        Placed(text: "請求書", x: 250, y: 780, size: 22),
        Placed(text: "架空大学 御中", x: 50, y: 730, size: 12),
        Placed(text: "請求番号", x: 360, y: 740), Placed(text: "請求日", x: 360, y: 722),
        Placed(text: "お支払期限", x: 360, y: 704),
        Placed(text: "INV-0001", x: 460, y: 740), Placed(text: "2026年12月22日", x: 460, y: 722),
        Placed(text: "2027年1月31日", x: 460, y: 704),
        Placed(text: "品名", x: 50, y: 600), Placed(text: "金額", x: 460, y: 600),
        Placed(text: "架空フィラメント 白 1kg", x: 50, y: 580), Placed(text: "12,800", x: 460, y: 580),
        Placed(text: "小計", x: 360, y: 520), Placed(text: "消費税 (10%)", x: 360, y: 502),
        Placed(text: "合計", x: 360, y: 484, size: 12),
        Placed(text: "12,800円", x: 460, y: 520), Placed(text: "1,280円", x: 460, y: 502),
        Placed(text: "14,080円", x: 460, y: 484, size: 12),
    ]

    private static func draw(_ pieces: [Placed], in context: CGContext) {
        for piece in pieces {
            let font = CTFontCreateWithName("Hiragino Sans" as CFString, piece.size, nil)
            let text = NSAttributedString(
                string: piece.text,
                attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            context.textPosition = CGPoint(x: piece.x, y: piece.y)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
    }

    /// - Parameter asImage: 紙を読み取った PDF のように、文字を画像にする
    private func pdf(_ lines: [String], asImage: Bool = false, password: String? = nil) throws -> URL {
        let pieces = lines.enumerated().map {
            Placed(text: $0.element, x: 60, y: 740 - CGFloat($0.offset) * 50, size: 20)
        }
        return try pdf(pieces, asImage: asImage, password: password)
    }

    private func pdf(_ pieces: [Placed], asImage: Bool = false, password: String? = nil) throws -> URL {
        let url = folder.appending(path: "\(UUID().uuidString).pdf")
        var page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let options = password.map {
            [kCGPDFContextUserPassword: $0, kCGPDFContextOwnerPassword: $0] as CFDictionary
        }
        let context = try #require(CGContext(url as CFURL, mediaBox: &page, options))
        context.beginPDFPage(nil)
        if asImage {
            let bitmap = try #require(
                CGContext(
                    data: nil, width: 1190, height: 1684, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            bitmap.setFillColor(gray: 1, alpha: 1)
            bitmap.fill(CGRect(x: 0, y: 0, width: 1190, height: 1684))
            bitmap.setFillColor(gray: 0, alpha: 1)
            bitmap.scaleBy(x: 2, y: 2)
            Self.draw(pieces, in: bitmap)
            context.draw(try #require(bitmap.makeImage()), in: page)
        } else {
            Self.draw(pieces, in: context)
        }
        context.endPDFPage()
        context.closePDF()
        return url
    }

    @Test("文字の入った PDF も、画像の PDF も、同じ金額と日付が読める", arguments: [false, true])
    func read(asImage: Bool) async throws {
        let text = try await DocumentReader.text(
            of: Data(contentsOf: pdf(Self.lines, asImage: asImage)))
        #expect(text.source == (asImage ? .recognized : .embedded))
        let facts = DocumentFacts(lines: text.lines)
        #expect(facts.amounts.first == 14080, "読めた文字: \(text.lines)")
        #expect(facts.dates.first?.text == "2026-12-22", "読めた文字: \(text.lines)")
        // CI の Mac の文字認識は、見出しを「請求者」と読む。読み違いの多さは measure-documents で測る
        if !asImage { #expect(facts.kind == .invoice, "読めた文字: \(text.lines)") }
    }

    @Test("見出しと値が離れて書かれていても、同じ高さにあるものを結び付ける", arguments: [false, true])
    func table(asImage: Bool) async throws {
        let text = try await DocumentReader.text(of: Data(contentsOf: pdf(Self.table, asImage: asImage)))
        #expect(text.source == (asImage ? .recognized : .embedded))
        let facts = DocumentFacts(lines: text.lines)
        #expect(facts.amounts.first == 14080, "読めた文字: \(text.lines)")
        // CI の Mac の文字認識は「請求日」を「請来日」と読むので、画像では、見出しと同じ行になったかを見る
        #expect(text.lines.contains { $0.hasSuffix("日 2026年12月22日") }, "読めた文字: \(text.lines)")
        if !asImage { #expect(facts.decisiveDate?.text == "2026-12-22", "読めた文字: \(text.lines)") }
    }

    @Test("横向きに回して表示するページも、見える向きで行にする", arguments: [90, 180, 270])
    func rotated(by degrees: Int) async throws {
        let text = try await DocumentReader.text(of: turnedTable(by: degrees))
        let facts = DocumentFacts(lines: text.lines)
        #expect(facts.amounts.first == 14080, "読めた文字: \(text.lines)")
        #expect(facts.decisiveDate?.text == "2026-12-22", "読めた文字: \(text.lines)")
    }

    /// 中身を反時計回りに回して書き、同じだけ時計回りに回して表示する PDF
    private func turnedTable(by degrees: Int) throws -> Data {
        let size = CGSize(width: 595, height: 842)
        let isSideways = degrees % 180 != 0
        var box = CGRect(
            x: 0, y: 0, width: isSideways ? size.height : size.width,
            height: isSideways ? size.width : size.height)
        let data = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.translateBy(x: box.width / 2, y: box.height / 2)
        context.rotate(by: CGFloat(degrees) * .pi / 180)
        context.translateBy(x: -size.width / 2, y: -size.height / 2)
        Self.draw(Self.table, in: context)
        context.endPDFPage()
        context.closePDF()
        let turned = try #require(PDFDocument(data: data as Data))
        try #require(turned.page(at: 0)).rotation = degrees
        return try #require(turned.dataRepresentation())
    }

    @Test("パスワードの要る PDF と、PDF ではないファイルは、読めないと伝える")
    func unreadable() async throws {
        let locked = try pdf(Self.lines, password: "dummy")
        let broken = folder.appending(path: "壊れた.pdf")
        try Data("PDF ではない".utf8).write(to: broken)
        for data in [try Data(contentsOf: locked), try Data(contentsOf: broken), Data()] {
            await #expect(throws: DocumentReadError.self) { try await DocumentReader.text(of: data) }
        }
    }

    @Test("文字がほとんど無いか、数字の無い PDF は、文字認識に回す")
    func isMeaningful() {
        #expect(DocumentReader.isMeaningful(Self.lines.joined()))
        #expect(!DocumentReader.isMeaningful("Page 1"))
        #expect(!DocumentReader.isMeaningful(String(repeating: "透かし", count: 20)))
    }

    @Test("同じ高さの文字を、左から順に 1 行にする")
    func rows() {
        let pieces: [(text: String, box: CGRect)] = [
            ("14,080円", CGRect(x: 0.6, y: 0.502, width: 0.2, height: 0.02)),
            ("下", CGRect(x: 0.1, y: 0.4, width: 0.1, height: 0.02)),
            ("合計", CGRect(x: 0.1, y: 0.5, width: 0.1, height: 0.02)),
        ]
        #expect(DocumentReader.rows(of: pieces) == ["合計 14,080円", "下"])
    }

    @Test("隣の行に少し重なる大きい字があっても、同じ高さの見出しと値を分けない")
    func rowsBesideLargerText() {
        let pieces: [(text: String, box: CGRect)] = [
            ("宛名", CGRect(x: 0.1, y: 0.505, width: 0.2, height: 0.016)),
            ("請求日", CGRect(x: 0.6, y: 0.500, width: 0.1, height: 0.012)),
            ("2026年12月22日", CGRect(x: 0.8, y: 0.502, width: 0.1, height: 0.012)),
        ]
        #expect(DocumentReader.rows(of: pieces).contains { $0.hasSuffix("請求日 2026年12月22日") })
    }

    @Test("字の大きさが違っても、同じ高さなら 1 行にし、上下の行はつなげない")
    func rowsOfMixedSizes() {
        let pieces: [(text: String, box: CGRect)] = [
            ("小計", CGRect(x: 0.1, y: 0.514, width: 0.1, height: 0.01)),
            ("12,800円", CGRect(x: 0.6, y: 0.514, width: 0.1, height: 0.01)),
            ("合計", CGRect(x: 0.1, y: 0.50, width: 0.1, height: 0.01)),
            ("14,080円", CGRect(x: 0.6, y: 0.498, width: 0.2, height: 0.024)),
        ]
        #expect(DocumentReader.rows(of: pieces) == ["小計 12,800円", "合計 14,080円"])
    }
}
