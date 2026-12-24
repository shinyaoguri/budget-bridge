import BudgetBridgeCore
import BudgetBridgeDocuments
import BudgetBridgeFiles
import Foundation

/// 管理している案件の名前を正解とみなし、中の PDF をどれだけ正しく読めるかを測る。
///
/// 読むだけで、何も変更しない。出すのは件数・割合・時間だけで、書類の中身や名前は出さない。
@main
enum MeasureDocuments {
    static func main() async {
        guard CommandLine.arguments.count == 2 else {
            fail("使い方: swift run measure-documents <管理しているフォルダ>")
        }
        let root = URL(filePath: CommandLine.arguments[1], directoryHint: .isDirectory)
        guard let scan = try? FolderScanner.scan(root, fetching: true) else { fail("フォルダを読めません") }
        let ledger = Ledger.read(root: scan.root)
        guard !ledger.cards.isEmpty else { fail("案件が見つかりません") }

        let (results, cases) = await measure(ledger.cards, in: scan.urls) { done, total in
            FileHandle.standardError.write(Data("\r書類 \(done)/\(total) 件".utf8))
        }
        FileHandle.standardError.write(Data("\n\n".utf8))
        guard !results.isEmpty else { fail("案件の中に PDF がありません") }
        print(Report(results: results, cases: cases, isModelAvailable: TitleSuggester.isAvailable).text)
    }

    private static func fail(_ message: String) -> Never {
        FileHandle.standardError.write(Data((message + "\n").utf8))
        exit(1)
    }

    static func measure(
        _ cards: [Board.Card], in urls: [FolderPath: URL], usesModel: Bool = TitleSuggester.isAvailable,
        progress: @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in }
    ) async -> (documents: [Measured], cases: [MeasuredCase]) {
        let documents = cards.enumerated().flatMap { index, card in
            let files = urls[card.id].flatMap { try? FolderScanner.files(in: $0) } ?? []
            return files.filter { !$0.isFolder && $0.name.lowercased().hasSuffix(".pdf") }
                .map { (item: index, name: card.item.name, file: $0) }
        }
        var results: [Measured] = []
        var sources: [Int: [DocumentProposal.Source]] = [:]
        for (item, name, file) in documents {
            let (result, source) = await measure(file, item: item, answer: name, usesModel: usesModel)
            results.append(result)
            if let source { sources[item, default: []].append(source) }
            progress(results.count, documents.count)
        }
        let cases = sources.map { MeasuredCase(DocumentProposal($0.value), answer: cards[$0.key].item.name) }
        return (results, cases)
    }

    private static func measure(
        _ file: CaseFile, item: Int, answer: CaseName, usesModel: Bool
    ) async -> (Measured, DocumentProposal.Source?) {
        let clock = ContinuousClock()
        let start = clock.now
        guard let data = try? Data(contentsOf: file.url), let text = try? await DocumentReader.text(of: data)
        else {
            return (Measured(item: item, source: .unreadable), nil)
        }
        let facts = DocumentFacts(lines: text.lines)
        var result = Measured(item: item, source: text.source == .embedded ? .embedded : .recognized)
        result.readSeconds = (clock.now - start) / .seconds(1)
        // `約` の付いた金額は、まだ正解とは言えない
        if let amount = answer.amount, !amount.isApproximate {
            result.amount = Measured.Outcome(facts.amounts, answer: amount.yen)
        }
        if let date = answer.date { result.date = Measured.Outcome(facts.dates, answer: date) }
        let kindInName = DocumentKind(in: file.name)
        if let kindInName { result.isKindRight = facts.kind == kindInName }
        let kind = DocumentKind.of(fileName: file.name, facts: facts)
        let source = DocumentProposal.Source(kind: kind, facts: facts)

        guard usesModel, !answer.title.isEmpty else { return (result, source) }
        let titleStart = clock.now
        if let title = try? await TitleSuggester.title(for: text), !title.isEmpty {
            result.titleSimilarity = similarity(title, answer.title)
            result.titleSeconds = (clock.now - titleStart) / .seconds(1)
        } else {
            result.didTitleFail = true
        }
        return (result, source)
    }
}
