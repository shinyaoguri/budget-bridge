import AppKit
import PDFKit

/// 1 回で印刷できるように、いくつかの PDF をつないだもの
@MainActor
public final class PrintBundle {
    /// 印刷に入れられない理由
    public enum Problem: Error, Hashable, Sendable {
        /// 壊れているか、PDF ではない
        case unreadable
        case locked
        /// 作った人が、印刷を許していない
        case notPermitted
    }

    public private(set) var pages: [PDFPage] = []
    /// ページだけでは中身を保てないので、印刷が終わるまで残す
    private var sources: [PDFDocument] = []

    public init() {}

    /// 最後に 1 つ足す。足せなければ、何も変えない
    public func add(_ data: Data) throws(Problem) {
        guard let source = PDFDocument(data: data) else { throw .unreadable }
        guard !source.isLocked else { throw .locked }
        // 自分で描くので、制限は PDFKit に任せられない
        guard source.allowsPrinting else { throw .notPermitted }
        let found = (0..<source.pageCount).compactMap { source.page(at: $0) }
        guard !found.isEmpty, found.count == source.pageCount else { throw .unreadable }
        pages += found
        sources.append(source)
    }

    /// - Parameter title: 印刷の一覧と、PDF に保存するときの名前に使う
    public func operation(title: String, info: NSPrintInfo = .shared) -> NSPrintOperation {
        // `NSPrintOperation` は渡したものを写して使うので、元の設定は変わらない
        let operation = NSPrintOperation(view: PrintedPages(self), printInfo: info)
        let info = operation.printInfo
        // 用紙の全体を受け取り、印刷できる範囲には自分で収める
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        operation.jobTitle = title
        operation.canSpawnSeparateThread = false
        operation.printPanel.options.formUnion([.showsPaperSize, .showsPreview])
        return operation
    }
}

/// 用紙 1 枚に 1 ページずつ描く
///
/// `PDFDocument.printOperation` は、プリンタの余白が上下左右で違うと、印刷できない端まで中身をずらす。
private final class PrintedPages: NSView {
    private let bundle: PrintBundle

    init(_ bundle: PrintBundle) {
        self.bundle = bundle
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    private var info: NSPrintInfo { NSPrintOperation.current?.printInfo ?? .shared }

    /// 印刷画面で用紙を変えるたびに呼ばれる
    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        let paper = info.paperSize
        setFrameSize(CGSize(width: paper.width, height: paper.height * CGFloat(bundle.pages.count)))
        range.pointee = NSRange(location: 1, length: bundle.pages.count)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect {
        let paper = info.paperSize
        return CGRect(
            x: 0, y: paper.height * CGFloat(bundle.pages.count - page), width: paper.width,
            height: paper.height)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        for (index, page) in bundle.pages.enumerated() {
            let sheet = rectForPage(index + 1)
            guard sheet.insetBy(dx: 1, dy: 1).intersects(dirtyRect) else { continue }
            let area = info.imageablePageBounds.offsetBy(dx: sheet.minX, dy: sheet.minY)
            draw(page, in: area, context)
        }
    }

    /// 印刷できる範囲の中央に置く。大きければ縮め、向きを変えたほうが大きく入るなら回す。広げはしない
    private func draw(_ page: PDFPage, in area: CGRect, _ context: CGContext) {
        let bounds = page.bounds(for: .cropBox).size
        let isTurned = page.rotation % 180 != 0
        let size = isTurned ? CGSize(width: bounds.height, height: bounds.width) : bounds
        guard size.width > 0, size.height > 0 else { return }
        let upright = min(1, area.width / size.width, area.height / size.height)
        let sideways = min(1, area.width / size.height, area.height / size.width)
        context.saveGState()
        defer { context.restoreGState() }
        context.translateBy(x: area.midX, y: area.midY)
        if sideways > upright { context.rotate(by: .pi / 2) }
        let scale = max(upright, sideways)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -size.width / 2, y: -size.height / 2)
        context.clip(to: CGRect(origin: .zero, size: size))
        page.draw(with: .cropBox, to: context)
    }
}
