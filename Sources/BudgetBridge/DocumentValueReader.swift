import BudgetBridgeCore
import BudgetBridgeDocuments
import Foundation
import Observation

/// 書類の中身から値を読み、件名の案を頼む。新しい案件と、すでにある案件で同じように使う
@MainActor @Observable
final class DocumentValueReader<ID: Hashable & Sendable> {
    typealias Extract = DocumentImport.Extract
    typealias Suggest = DocumentImport.Suggest

    private(set) var isSuggesting = false
    /// 件名の案を後から頼めるように、読めた文字を残す
    @ObservationIgnored private var texts: [ID: DocumentText] = [:]
    @ObservationIgnored private let extract: Extract
    @ObservationIgnored private let suggest: Suggest

    init(extract: @escaping Extract, suggest: @escaping Suggest) {
        self.extract = extract
        self.suggest = suggest
    }

    /// 取得を待って 1 つが止まっても、ほかは読めるようにする。多くても、文字の認識を一度に始めすぎない
    ///
    /// - Parameters:
    ///   - next: 次に読む書類。`nil` なら、もう読まない
    ///   - finish: 次に読む書類が無くなるたびに呼ぶ
    func readEach<Item: Sendable>(
        next: @escaping @MainActor () -> Item?, read: @escaping @MainActor (Item) async -> Void,
        finish: @escaping @MainActor () async -> Void
    ) async {
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<4 {
                group.addTask { await self.work(next: next, read: read, finish: finish) }
            }
        }
    }

    private func work<Item: Sendable>(
        next: @MainActor () -> Item?, read: @MainActor (Item) async -> Void,
        finish: @MainActor () async -> Void
    ) async {
        while let item = next() { await read(item) }
        await finish()
    }

    /// - Returns: 文字を読めなければ `nil`
    func facts(in data: Data, of id: ID) async -> DocumentFacts? {
        let text = try? await extract(data)
        texts[id] = text
        return text.map { DocumentFacts(lines: $0.lines) }
    }

    /// 件名の案を 1 つずつ頼む。すでに頼んでいる途中なら、そちらが続きも頼む
    ///
    /// - Parameters:
    ///   - next: 次に頼む書類。`nil` なら、もう頼まない
    ///   - keep: 件名の案を受け取る。作れなければ空
    func suggestTitles(
        next: () -> ID?, start: (ID) -> Void = { _ in }, keep: (ID, _ title: String) -> Void
    ) async {
        guard !isSuggesting else { return }
        isSuggesting = true
        defer { isSuggesting = false }
        while !Task.isCancelled, let id = next(), let text = texts[id] {
            start(id)
            keep(id, (try? await suggest(text)) ?? "")
        }
    }
}

extension [URL] {
    /// 同じファイルは 1 つにする。順番は変えない
    var uniqueFiles: [URL] {
        var seen: Set<URL> = []
        return filter { seen.insert($0.standardizedFileURL).inserted }
    }
}
