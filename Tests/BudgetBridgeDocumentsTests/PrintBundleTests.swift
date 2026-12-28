import AppKit
import CoreGraphics
import PDFKit
import Testing

@testable import BudgetBridgeDocuments

/// いくつかの PDF をつなぎ、1 つの印刷にする。プリンタには送らず、ファイルに出して確かめる
@MainActor @Suite struct PrintBundleTests {
    private static let a4 = CGSize(width: 595, height: 842)

    /// ページごとに、端まで塗った PDF
    private func pdf(_ sizes: [CGSize], options: [CFString: Any] = [:]) throws -> Data {
        let data = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: data))
        let context = try #require(CGContext(consumer: consumer, mediaBox: nil, options as CFDictionary))
        for size in sizes {
            var box = CGRect(origin: .zero, size: size)
            context.beginPage(mediaBox: &box)
            context.setFillColor(gray: 0, alpha: 1)
            context.fill(box)
            context.endPage()
        }
        context.closePDF()
        return data as Data
    }

    private func widths(_ bundle: PrintBundle) -> [CGFloat] {
        (0..<bundle.document.pageCount).compactMap {
            bundle.document.page(at: $0)?.bounds(for: .mediaBox).width
        }
    }

    @Test("足した順に、すべてのページをつなぐ")
    func joins() throws {
        let bundle = PrintBundle()
        #expect(bundle.isEmpty)
        try bundle.add(pdf([CGSize(width: 100, height: 200), CGSize(width: 110, height: 200)]))
        try bundle.add(pdf([CGSize(width: 120, height: 200)]))
        #expect(widths(bundle) == [100, 110, 120])
    }

    @Test("開けないもの、パスワードの要るもの、印刷を許していないものは断り、残りだけにする")
    func refuses() throws {
        let bundle = PrintBundle()
        #expect(throws: PrintBundle.Problem.unreadable) { try bundle.add(Data("PDF ではない".utf8)) }
        #expect(throws: PrintBundle.Problem.unreadable) { try bundle.add(Data()) }
        let locked = try pdf(
            [Self.a4], options: [kCGPDFContextUserPassword: "a", kCGPDFContextOwnerPassword: "b"])
        #expect(throws: PrintBundle.Problem.locked) { try bundle.add(locked) }
        let restricted = try pdf(
            [Self.a4], options: [kCGPDFContextOwnerPassword: "b", kCGPDFContextAllowsPrinting: false])
        #expect(throws: PrintBundle.Problem.notPermitted) { try bundle.add(restricted) }
        #expect(bundle.isEmpty)
        try bundle.add(pdf([Self.a4]))
        #expect(bundle.document.pageCount == 1)
    }

    @Test("A4 はそのままの大きさで、A3 と横向きは用紙に収めて、1 ページずつ出す")
    func fitsPaper() throws {
        let bundle = PrintBundle()
        try bundle.add(pdf([Self.a4, CGSize(width: 842, height: 1191)]))
        try bundle.add(pdf([CGSize(width: 842, height: 595)]))

        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        let info = NSPrintInfo()
        info.paperSize = Self.a4
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file
        let operation = try #require(bundle.operation(title: "電球", info: info))
        #expect(operation.jobTitle == "電球")
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        #expect(operation.run())

        let printed = try #require(PDFDocument(url: file))
        #expect(printed.pageCount == 3)
        for index in 0..<printed.pageCount {
            let page = try #require(printed.page(at: index))
            let bounds = page.bounds(for: .mediaBox)
            // 端まで塗ってあるので、縮みすぎると白く残り、はみ出すと縦横のどちらかが切れたまま黒くなる
            let dark = try darkShare(of: page)
            #expect(dark > 0.9, "\(index + 1) ページ目: 黒い割合 \(dark)、用紙 \(bounds)")
        }
    }

    private func darkShare(of page: PDFPage) throws -> Double {
        let size = CGSize(width: 200, height: 283)
        let image = try #require(
            page.thumbnail(of: size, for: .mediaBox).cgImage(forProposedRect: nil, context: nil, hints: nil))
        var pixels = [UInt8](repeating: 255, count: image.width * image.height)
        let context = try #require(
            CGContext(
                data: &pixels, width: image.width, height: image.height, bitsPerComponent: 8,
                bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Double(pixels.count { $0 < 128 }) / Double(pixels.count)
    }
}
