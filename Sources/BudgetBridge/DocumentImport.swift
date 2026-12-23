import AppKit
import BudgetBridgeCore
import BudgetBridgeFiles
import Observation
import PDFKit

/// 新しい案件に入れようとしている書類。閉じるまで、フォルダにも元の書類にも触れない
@MainActor @Observable
final class DocumentImport {
    typealias Read = @Sendable (URL) throws -> (document: SourceDocument, data: Data)

    struct Entry: Identifiable {
        enum State {
            case loading
            case ready(SourceDocument, Preview)
            case failed(DocumentProblem)
        }

        let id = UUID()
        let url: URL
        fileprivate(set) var state = State.loading

        /// ディスク上の名前。リンクなら、指している書類の名前になる
        var diskName: String {
            if case .ready(let document, _) = state { document.name } else { url.lastPathComponent }
        }
        var name: String { diskName.replacingOccurrences(of: ":", with: "/") }
    }

    /// 画面に見せる中身
    enum Preview {
        case pdf(PDFDocument)
        case image(NSImage)
        /// ここでは見せられない形
        case none
    }

    private(set) var entries: [Entry]
    /// 中身を見せている書類
    var shown: Entry.ID?
    @ObservationIgnored private var started: Set<Entry.ID> = []
    @ObservationIgnored private let read: Read

    init(_ urls: [URL], read: @escaping Read = { try SourceDocument.read($0) }) {
        var seen: Set<URL> = []
        entries = urls.filter { seen.insert($0.standardizedFileURL).inserted }.map { Entry(url: $0) }
        self.read = read
        shown = entries.first?.id
    }

    /// 写しを入れられる書類。まだ読んでいるか、読めないものがあれば `nil`
    var documents: [SourceDocument]? {
        var found: [SourceDocument] = []
        for entry in entries {
            guard case .ready(let document, _) = entry.state else { return nil }
            found.append(document)
        }
        for (index, name) in DocumentName.unique(found.map(\.name)).enumerated() { found[index].name = name }
        return found
    }

    var shownEntry: Entry? { entries.first { $0.id == shown } }

    var hasFailure: Bool {
        entries.contains { if case .failed = $0.state { true } else { false } }
    }

    /// 取得を待って 1 つが止まっても、ほかは読めるようにする
    func load() async {
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 { group.addTask { await self.loadRemaining() } }
        }
    }

    private func loadRemaining() async {
        while let entry = entries.first(where: { !started.contains($0.id) }) {
            started.insert(entry.id)
            let (read, url) = (read, entry.url)
            let result = await onOwnThread { try read(url) }
            // 待っている間に外したかもしれない
            guard let index = entries.firstIndex(where: { $0.id == entry.id }) else { continue }
            entries[index].state =
                switch result {
                case .success(let found): .ready(found.document, Self.preview(of: found.data))
                case .failure(let error):
                    .failed(error as? DocumentProblem ?? .other(error.localizedDescription))
                }
        }
    }

    /// この書類は案件に入れない
    func remove(_ id: Entry.ID) {
        guard entries.count > 1, let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries.remove(at: index)
        if shown == id { shown = entries[min(index, entries.count - 1)].id }
    }

    private static func preview(of data: Data) -> Preview {
        if let document = PDFDocument(data: data) { return .pdf(document) }
        return NSImage(data: data).map(Preview.image) ?? .none
    }
}

/// 作ろうとしている案件と、入れる書類
struct CaseEntry: Identifiable {
    var new: NewCase
    /// 手で作るときは `nil`
    var documents: DocumentImport?

    var id: UUID { new.id }
}
