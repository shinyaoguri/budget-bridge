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

    @Test("A3 も横向きも、縦横の比を変えずに A4 の用紙に収め、1 ページずつ出す")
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
            // 端まで塗ってあるので、黒い所の大きさが、印刷された書類の大きさになる
            let (paper, dark) = try darkBox(of: page)
            #expect(dark.width > paper.width * 0.9 && dark.height > paper.height * 0.9, "\(index): \(dark)")
            // はみ出して切れると、周りの余白が無くなる
            #expect(
                CGRect(origin: .zero, size: paper).insetBy(dx: 1, dy: 1).contains(dark), "\(index): \(dark)")
            #expect(abs(dark.height / dark.width - 842 / 595) < 0.03, "\(index): \(dark)")
        }
    }

    private func darkBox(of page: PDFPage) throws -> (paper: CGSize, dark: CGRect) {
        let size = page.bounds(for: .mediaBox).size
        let width = Int(size.width)
        let height = Int(size.height)
        var pixels = [UInt8](repeating: 255, count: width * height)
        try pixels.withUnsafeMutableBytes { buffer in
            let context = try #require(
                CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue))
            page.draw(with: .mediaBox, to: context)
        }
        let dark = pixels.indices.filter { pixels[$0] < 128 }
        let columns = dark.map { $0 % width }
        let rows = dark.map { $0 / width }
        let left = try #require(columns.min())
        let right = try #require(columns.max())
        let top = try #require(rows.min())
        let bottom = try #require(rows.max())
        return (
            CGSize(width: width, height: height),
            CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
        )
    }
}
