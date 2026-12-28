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

    public let document = PDFDocument()
    /// ページが元の PDF の中身を使うので、印刷が終わるまで残す
    private var sources: [PDFDocument] = []

    public init() {}

    public var isEmpty: Bool { document.pageCount == 0 }

    /// 最後に 1 つ足す。足せなければ、何も変えない
    public func add(_ data: Data) throws(Problem) {
        guard let source = PDFDocument(data: data) else { throw .unreadable }
        guard !source.isLocked else { throw .locked }
        // ページを写すと制限が外れるので、ここで断る
        guard source.allowsPrinting else { throw .notPermitted }
        let pages = (0..<source.pageCount).compactMap { source.page(at: $0)?.copy() as? PDFPage }
        guard !pages.isEmpty, pages.count == source.pageCount else { throw .unreadable }
        for page in pages { document.insert(page, at: document.pageCount) }
        sources.append(source)
    }

    /// - Parameters:
    ///   - title: 印刷の一覧と、PDF に保存するときの名前に使う
    /// - Returns: 作れなければ `nil`
    public func operation(title: String, info: NSPrintInfo = .shared) -> NSPrintOperation? {
        guard let info = info.copy() as? NSPrintInfo else { return nil }
        // 書類には余白がすでにある。既定の余白を重ねると、その分だけ縮む
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        // 大判のページと横向きのページを、用紙からはみ出させない
        let operation = document.printOperation(for: info, scalingMode: .pageScaleDownToFit, autoRotate: true)
        operation?.jobTitle = title
        operation?.printPanel.options.formUnion([.showsPaperSize, .showsPreview])
        return operation
    }
}
