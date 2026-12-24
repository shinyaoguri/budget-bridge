import AppKit
import BudgetBridgeCore
import BudgetBridgeDocuments
import BudgetBridgeFiles
import Observation
import PDFKit

/// 新しい案件に入れようとしている書類。閉じるまで、フォルダにも元の書類にも触れない
@MainActor @Observable
final class DocumentImport {
    typealias Read = @Sendable (URL) throws -> (document: SourceDocument, data: Data)
    typealias Extract = @Sendable (Data) async throws -> DocumentText
    typealias Suggest = @Sendable (DocumentText) async throws -> String

    static let extractText: Extract = { try await DocumentReader.text(of: $0) }
    static let suggestTitle: Suggest = {
        TitleSuggester.isAvailable ? try await TitleSuggester.title(for: $0) : ""
    }

    struct Entry: Identifiable {
        enum State {
            case loading
            case ready(SourceDocument, Preview)
            case failed(DocumentProblem)
        }

        let id = UUID()
        let url: URL
        fileprivate(set) var state = State.loading
        fileprivate(set) var reading = Reading.waiting
        /// 人が選び直した種類。種類なしを選んだら `.some(nil)`
        fileprivate var chosenKind: DocumentKind??

        /// ディスク上の名前。リンクなら、指している書類の名前になる
        var diskName: String {
            if case .ready(let document, _) = state { document.name } else { url.lastPathComponent }
        }
        var name: String { diskName.replacingOccurrences(of: ":", with: "/") }

        /// 元の名前から種類が分かれば、名前は変えない
        var isKindInName: Bool { DocumentKind(in: diskName) != nil }
        var kind: DocumentKind? { DocumentKind(in: diskName) ?? chosenKind ?? reading.facts?.kind }

        /// 案件の中で付ける、ディスク上の名前。重なったときの番号はまだ付いていない
        fileprivate var copyDiskName: String { DocumentName.adding(kind, to: diskName) }
        var copyName: String { copyDiskName.replacingOccurrences(of: ":", with: "/") }
    }

    /// 中身の文字から、値を読み取るところ。読めなくても、書類は入れられる
    enum Reading {
        case waiting
        /// - Parameter title: 件名の案。まだ試していなければ `nil`、作れなければ空
        case read(DocumentText, DocumentFacts, title: String?)
        case unreadable

        var facts: DocumentFacts? { if case .read(_, let facts, _) = self { facts } else { nil } }
        var title: String? { if case .read(_, _, let title) = self { title } else { nil } }
    }

    /// 画面に見せる中身
    enum Preview {
        case pdf(PDFDocument)
        case image(NSImage)
        /// ここでは見せられない形
        case none
    }

    /// 書類が 2 つ以上あるときの、案件への分け方
    enum Grouping {
        case together, separate
    }

    private(set) var entries: [Entry]
    private(set) var grouping = Grouping.together
    /// 1 枚ずつ別の案件にするとき、今が何枚目か。0 から数える
    private var index = 0
    /// 中身を見せている書類
    var shown: Entry.ID?
    @ObservationIgnored private var started: Set<Entry.ID> = []
    private var isSuggesting = false
    @ObservationIgnored private let read: Read
    @ObservationIgnored private let extract: Extract
    @ObservationIgnored private let suggest: Suggest

    /// - Parameters:
    ///   - extract: 中身から文字を取り出す
    ///   - suggest: 文字から件名の案を作る。作れなければ空
    init(
        _ urls: [URL], read: @escaping Read = { try ReceivedFiles.read($0) },
        extract: @escaping Extract = DocumentImport.extractText,
        suggest: @escaping Suggest = DocumentImport.suggestTitle
    ) {
        var seen: Set<URL> = []
        entries = urls.filter { seen.insert($0.standardizedFileURL).inserted }.map { Entry(url: $0) }
        self.read = read
        self.extract = extract
        self.suggest = suggest
        shown = entries.first?.id
    }

    /// 今作ろうとしている案件に入れる書類
    var included: [Entry] { grouping == .together ? entries : [entries[index]] }

    /// 分け方を選べるか。1 枚ずつ進め始めたら、もう変えられない
    var canRegroup: Bool { entries.count > 1 && index == 0 }

    /// 1 枚ずつ別の案件にするときの、今の枚数と全体。まとめるときは `nil`
    var position: (number: Int, total: Int)? {
        grouping == .separate ? (index + 1, entries.count) : nil
    }

    /// この後に、別の案件にする書類が残っているか
    var hasNext: Bool { grouping == .separate && index + 1 < entries.count }

    func group(_ grouping: Grouping) {
        guard canRegroup, grouping != self.grouping else { return }
        self.grouping = grouping
        showIncluded()
    }

    /// 次の書類へ進む
    ///
    /// - Returns: 進めたか。残っていなければ `false`
    func advance() -> Bool {
        guard hasNext else { return false }
        index += 1
        showIncluded()
        return true
    }

    private func showIncluded() {
        shown = included.first?.id
        Task { await suggestTitle() }
    }

    /// 案件に入れられる書類。まだ読んでいるか、読めないものがあれば `nil`
    var documents: [SourceDocument]? {
        var found: [SourceDocument] = []
        for entry in included {
            guard case .ready(var document, _) = entry.state else { return nil }
            document.name = entry.copyDiskName
            found.append(document)
        }
        for (index, name) in DocumentName.unique(found.map(\.name)).enumerated() { found[index].name = name }
        return found
    }

    var shownEntry: Entry? { entries.first { $0.id == shown } }

    var hasFailure: Bool {
        included.contains { if case .failed = $0.state { true } else { false } }
    }

    /// 書類から今までに読めた値
    var proposal: DocumentProposal {
        DocumentProposal(
            included.compactMap { entry in
                entry.reading.facts.map {
                    DocumentProposal.Source(kind: entry.kind, facts: $0, title: entry.reading.title)
                }
            })
    }

    /// まだ値が増えるかもしれないか
    var isReading: Bool {
        isSuggesting
            || included.contains {
                switch ($0.state, $0.reading) {
                case (.failed, _): false
                case (_, .waiting): true
                default: false
                }
            }
    }

    /// 種類を選び直す
    func choose(kind: DocumentKind?, for id: Entry.ID) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].chosenKind = .some(kind)
    }

    /// 取得を待って 1 つが止まっても、ほかは読めるようにする
    func load() async {
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask {
                    await self.loadRemaining()
                    await self.suggestTitle()
                }
            }
        }
    }

    private func loadRemaining() async {
        while !Task.isCancelled, let entry = entries.first(where: { !started.contains($0.id) }) {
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
            if case .success(let found) = result { await readValues(from: found.data, for: entry.id) }
            // 残りの書類を読み終わるまで、見せている書類の件名を待たせない
            if grouping == .separate { await suggestTitle() }
        }
    }

    private func readValues(from data: Data, for id: Entry.ID) async {
        let text = try? await extract(data)
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].reading =
            text.map { .read($0, DocumentFacts(lines: $0.lines), title: nil) } ?? .unreadable
    }

    /// いちばん優先する書類から件名の案を作る。作れなければ、次の書類で試す
    ///
    /// 内蔵モデルは 1 つに数秒かかるので、使わない案は作らない。1 枚ずつのときも、先の書類の案は作らない。
    private func suggestTitle() async {
        guard !isSuggesting else { return }
        isSuggesting = true
        defer { isSuggesting = false }
        while !Task.isCancelled {
            let read = included.filter { $0.reading.facts != nil }
            let next = DocumentProposal.inPriority(read, kind: \.kind)
                .first { $0.reading.title.map { DocumentProposal.usable($0) != nil } ?? true }
            guard let next, case .read(let text, let facts, nil) = next.reading else { return }
            let title = (try? await suggest(text)) ?? ""
            guard let index = entries.firstIndex(where: { $0.id == next.id }) else { continue }
            entries[index].reading = .read(text, facts, title: title)
        }
    }

    /// この書類は案件に入れない
    func remove(_ id: Entry.ID) {
        guard grouping == .together, entries.count > 1,
            let index = entries.firstIndex(where: { $0.id == id })
        else { return }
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
