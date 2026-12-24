import BudgetBridgeCore
import BudgetBridgeFiles
import CoreText
import Foundation
import Testing

@testable import MeasureDocuments

@Suite struct ReportTests {
    @Test("正解が何番目の候補かで分ける")
    func outcome() {
        #expect(Measured.Outcome([5, 1], answer: 5) == .first)
        #expect(Measured.Outcome([1, 5], answer: 5) == .candidate)
        #expect(Measured.Outcome([1, 2, 3, 4, 6, 5], answer: 5) == .wrong)
        #expect(Measured.Outcome([Int](), answer: 5) == .notFound)
    }

    @Test("案件ごとの正解は、いちばん良い書類で数える")
    func perCase() {
        let results = [
            Measured(item: 0, source: .embedded, amount: .wrong),
            Measured(item: 0, source: .embedded, amount: .first),
            Measured(item: 1, source: .recognized, amount: .notFound), Measured(item: 1, source: .unreadable),
        ]
        let text = Report(results: results, cases: [], isModelAvailable: false).text
        #expect(text.contains("書類 4 件 (案件 2 件)"))
        #expect(text.contains("■ 文字の入った PDF: 2 件\n  金額: 正解 1/2 件 (50%)、候補の中に正解 0 件、違うもの 1 件、見つからない 0 件"))
        #expect(
            text.contains(
                "としたとき)\n  金額: 正解 1/2 件 (50%)、候補の中に正解 0 件、違うもの 0 件、見つからない 1 件\n  日付: 正解 比べられるものなし"))
        #expect(text.contains("■ 開けない PDF: 1 件"))
        #expect(text.contains("この Mac では使えません"))
    }

    @Test("アプリが入れる値は、正しい・違う・空のままに分ける")
    func filling() {
        let answer = CaseName(
            date: CalendarDate(year: 2026, month: 12, day: 22), title: "ダミー電球",
            amount: Amount(parts: [14080]))
        func measured(_ lines: String...) -> MeasuredCase {
            let facts = DocumentFacts(lines: lines)
            return MeasuredCase(DocumentProposal([.init(kind: .invoice, facts: facts)]), answer: answer)
        }

        let right = measured("請求日 2026年12月22日", "ご請求金額 14,080円")
        #expect(right.date == .right)
        #expect(right.amount == .right)

        // 言葉の無い日付が 2 つあり、決めきれない。1 番目の候補が正解でも、アプリは空にする
        let undecided = measured("2026年12月22日", "2026年12月25日")
        #expect(undecided.date == .blank(isListed: true))
        #expect(undecided.amount == .blank(isListed: false))

        let wrong = measured("請求日 2026年12月1日", "ご請求金額 15,000円", "小計 14,080円")
        #expect(wrong.date == .wrong(isListed: false))
        #expect(wrong.amount == .wrong(isListed: true))

        let text = Report(results: [], cases: [right, undecided, wrong], isModelAvailable: false).text
        #expect(text.contains("  日付: 正しく入る 1/3 件 (33%)、違う値が入る 1 件、空のまま 1 件、候補から選び直せる 1 件"))
        #expect(text.contains("  金額: 正しく入る 1/3 件 (33%)、違う値が入る 1 件、空のまま 1 件、候補から選び直せる 1 件"))
    }

    @Test("約の付いた金額と、名前に無い日付は比べない")
    func noAnswer() {
        let answer = CaseName(title: "ダミー電球", amount: Amount(parts: [14080], isApproximate: true))
        let measured = MeasuredCase(DocumentProposal(), answer: answer)
        #expect(measured.amount == nil)
        #expect(measured.date == nil)
    }

    @Test("同じ製品名なら語順が違っても高く、別のものなら低い")
    func similar() {
        #expect(similarity("Acme フィラメント 白 1kg", "acme フィラメント　白　1KG") == 1)
        #expect(similarity("Acme フィラメント 白 1kg", "フィラメント 白 Acme 1kg") > 0.6)
        #expect(similarity("Acme フィラメント", "電球") == 0)
        #expect(similarity("", "") == 0)
    }

    @Test("案件の名前と比べて測り、結果に書類の中身や名前を出さない")
    func measure() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let item = root.appending(path: "科研費A_10万円/20_発注済/2026-12-22_ダミー電球_14080円")
        for folder in [item, root.appending(path: "科研費A_10万円/80_完了")] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        var page = CGRect(x: 0, y: 0, width: 595, height: 842)
        let context = try #require(
            CGContext(item.appending(path: "請求書.pdf") as CFURL, mediaBox: &page, nil))
        context.beginPDFPage(nil)
        for (index, line) in ["請求書 秘密商店", "請求日 2026年12月22日", "ご請求金額 14,080円"].enumerated() {
            context.textPosition = CGPoint(x: 60, y: 700 - index * 40)
            let font = CTFontCreateWithName("Hiragino Sans" as CFString, 20, nil)
            let text = NSAttributedString(
                string: line, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
            CTLineDraw(CTLineCreateWithAttributedString(text), context)
        }
        context.endPDFPage()
        context.closePDF()
        try Data("壊れた".utf8).write(to: item.appending(path: "壊れた.PDF"))
        try Data("メモ".utf8).write(to: item.appending(path: "メモ.txt"))

        let scan = try FolderScanner.scan(root, fetching: true)
        let (results, cases) = await MeasureDocuments.measure(
            Ledger.read(root: scan.root).cards, in: scan.urls, usesModel: false)
        #expect(results.count == 2)
        let read = try #require(results.first { $0.source == .embedded })
        #expect(read.amount == .first)
        #expect(read.date == .first)
        #expect(read.isKindRight == true)
        #expect(results.contains { $0.source == .unreadable })

        #expect(cases.count == 1)
        #expect(cases.first?.amount == .right)
        #expect(cases.first?.date == .right)

        let text = Report(results: results, cases: cases, isModelAvailable: false).text
        for secret in ["秘密商店", "電球", "14080", "14,080", "12-22", "科研費"] { #expect(!text.contains(secret)) }
    }
}
