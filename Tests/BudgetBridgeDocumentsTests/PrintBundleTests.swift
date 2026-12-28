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
        bundle.pages.map { $0.bounds(for: .mediaBox).width }
    }

    @Test("足した順に、すべてのページをつなぐ")
    func joins() throws {
        let bundle = PrintBundle()
        #expect(bundle.pages.isEmpty)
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
        #expect(bundle.pages.isEmpty)
        try bundle.add(pdf([Self.a4]))
        #expect(bundle.pages.count == 1)
    }

    /// 印刷する代わりに、PDF のファイルに出す
    private func printed(_ bundle: PrintBundle) throws -> (document: PDFDocument, area: CGRect) {
        let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        let info = NSPrintInfo()
        info.paperSize = Self.a4
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file
        let operation = bundle.operation(title: "電球", info: info)
        #expect(operation.jobTitle == "電球")
        operation.showsPrintPanel = false
        operation.showsProgressPanel = false
        #expect(operation.run())
        return (try #require(PDFDocument(data: Data(contentsOf: file))), info.imageablePageBounds)
    }

    @Test("A3 も横向きも回してあるページも、比を変えずに、印刷できる範囲の中央に収める")
    func fitsPaper() throws {
        let bundle = PrintBundle()
        let landscape = CGSize(width: 842, height: 595)
        try bundle.add(pdf([Self.a4, CGSize(width: 842, height: 1191), landscape]))
        let turned = try #require(PDFDocument(data: pdf([landscape])))
        turned.page(at: 0)?.rotation = 90
        try bundle.add(#require(turned.dataRepresentation()))

        let (document, area) = try printed(bundle)
        #expect(document.pageCount == 4)
        for index in 0..<document.pageCount {
            // 端まで塗ってあるので、黒い所が、印刷された書類の場所になる
            let dark = try darkBox(of: #require(document.page(at: index)))
            #expect(area.insetBy(dx: -1.5, dy: -1.5).contains(dark), "\(index): \(dark) \(area)")
            #expect(abs(dark.midX - area.midX) < 2 && abs(dark.midY - area.midY) < 2, "\(index): \(dark)")
            #expect(abs(dark.height / dark.width - 842 / 595) < 0.02, "\(index): \(dark)")
            #expect(dark.width > area.width - 3 || dark.height > area.height - 3, "\(index): \(dark)")
        }
    }

    @Test("初めの設定が両面でも片面で始め、元の設定は変えない")
    func startsSingleSided() throws {
        let bundle = PrintBundle()
        try bundle.add(pdf([Self.a4]))
        let info = NSPrintInfo()
        PMSetDuplex(OpaquePointer(info.pmPrintSettings()), PMDuplexMode(kPMDuplexNoTumble))
        info.updateFromPMPrintSettings()
        let operation = bundle.operation(title: "電球", info: info)
        #expect(try duplex(operation.printInfo) == PMDuplexMode(kPMDuplexNone))
        #expect(try duplex(info) == PMDuplexMode(kPMDuplexNoTumble))
    }

    private func duplex(_ info: NSPrintInfo) throws -> PMDuplexMode {
        var mode = PMDuplexMode(0)
        try #require(PMGetDuplex(OpaquePointer(info.pmPrintSettings()), &mode) == noErr)
        return mode
    }

    @Test("用紙より小さいページは、広げも回しもしない")
    func keepsSmall() throws {
        let bundle = PrintBundle()
        try bundle.add(pdf([CGSize(width: 300, height: 100)]))
        let dark = try darkBox(of: #require(printed(bundle).document.page(at: 0)))
        #expect(abs(dark.width - 300) < 2 && abs(dark.height - 100) < 2, "\(dark)")
    }

    private func darkBox(of page: PDFPage) throws -> CGRect {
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
        // 画像の行は上から、用紙の座標は下から数える
        return CGRect(
            x: left, y: height - 1 - bottom, width: right - left + 1, height: bottom - top + 1)
    }
}
