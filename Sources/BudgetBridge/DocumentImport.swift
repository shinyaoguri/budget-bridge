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
        var kind: DocumentKind? {
            DocumentKind.of(fileName: diskName, chosen: chosenKind, facts: reading.facts)
        }

        /// 読めた値。まだ読めていなければ `nil`
        fileprivate var source: DocumentProposal.Source? {
            guard case .read(let facts, let title) = reading else { return nil }
            return DocumentProposal.Source(kind: kind, facts: facts, title: title)
        }

        /// 案件の中で付ける、ディスク上の名前。重なったときの番号はまだ付いていない
        fileprivate var copyDiskName: String { DocumentName.adding(kind, to: diskName) }
        var copyName: String { copyDiskName.replacingOccurrences(of: ":", with: "/") }
    }

    /// 中身の文字から、値を読み取るところ。読めなくても、書類は入れられる
    enum Reading {
        case waiting
        /// - Parameter title: 件名の案。まだ試していなければ `nil`、作れなければ空
        case read(DocumentFacts, title: String?)
        case unreadable

        var facts: DocumentFacts? { if case .read(let facts, _) = self { facts } else { nil } }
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
    @ObservationIgnored private let read: Read
    private let values: DocumentValueReader<Entry.ID>

    /// - Parameters:
    ///   - extract: 中身から文字を取り出す
    ///   - suggest: 文字から件名の案を作る。作れなければ空
    init(
        _ urls: [URL], read: @escaping Read = { try ReceivedFiles.read($0) },
        extract: @escaping Extract = DocumentImport.extractText,
        suggest: @escaping Suggest = DocumentImport.suggestTitle
    ) {
        entries = urls.uniqueFiles.map { Entry(url: $0) }
        self.read = read
        values = DocumentValueReader(extract: extract, suggest: suggest)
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
    var proposal: DocumentProposal { DocumentProposal(included.compactMap(\.source)) }

    /// まだ値が増えるかもしれないか
    var isReading: Bool {
        values.isSuggesting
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

    func load() async {
        await values.readEach {
            guard !Task.isCancelled,
                let id = self.entries.lazy.map(\.id).first(where: { !self.started.contains($0) })
            else { return nil }
            self.started.insert(id)
            return id
        } read: {
            await self.load($0)
        } finish: {
            await self.suggestTitle()
        }
    }

    private func load(_ id: Entry.ID) async {
        guard let url = entries.first(where: { $0.id == id })?.url else { return }
        let read = read
        let result = await onOwnThread { try read(url) }
        // 待っている間に外したかもしれない
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[index].state =
            switch result {
            case .success(let found): .ready(found.document, Self.preview(of: found.data))
            case .failure(let error): .failed(error as? DocumentProblem ?? .other(error.localizedDescription))
            }
        if case .success(let found) = result {
            let facts = await values.facts(in: found.data, of: id)
            if let index = entries.firstIndex(where: { $0.id == id }) {
                entries[index].reading = facts.map { .read($0, title: nil) } ?? .unreadable
            }
        }
        // 残りの書類を読み終わるまで、見せている書類の件名を待たせない
        if grouping == .separate { await suggestTitle() }
    }

    /// 今作ろうとしている案件の分だけを頼む。1 枚ずつのときに、先の書類の案は作らない
    private func suggestTitle() async {
        await values.suggestTitles {
            DocumentProposal.nextToTitle(included, source: \.source)?.id
        } keep: { id, title in
            guard let index = entries.firstIndex(where: { $0.id == id }),
                case .read(let facts, _) = entries[index].reading
            else { return }
            entries[index].reading = .read(facts, title: title)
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
