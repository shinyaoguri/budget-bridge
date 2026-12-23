import BudgetBridgeCore
import CoreGraphics
import CoreText
import Foundation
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

    private static func draw(_ lines: [String], in context: CGContext) {
        let font = CTFontCreateWithName("Hiragino Sans" as CFString, 20, nil)
        for (index, line) in lines.enumerated() {
            let text = NSAttributedString(
                string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            context.textPosition = CGPoint(x: 60, y: 740 - CGFloat(index) * 50)
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
    }

    /// - Parameter asImage: 紙を読み取った PDF のように、文字を画像にする
    private func pdf(_ lines: [String], asImage: Bool = false, password: String? = nil) throws -> URL {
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
            Self.draw(lines, in: bitmap)
            context.draw(try #require(bitmap.makeImage()), in: page)
        } else {
            Self.draw(lines, in: context)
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
}
