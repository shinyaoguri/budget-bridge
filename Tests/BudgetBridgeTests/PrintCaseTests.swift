import BudgetBridgeCore
import CoreGraphics
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge
@testable import BudgetBridgeFiles

/// 案件の中の PDF をまとめて印刷する。テストでは印刷画面を出さない
@MainActor @Suite final class PrintCaseTests {
    private let root: URL
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])
    private var folder: URL { root.appending(path: "科研費A_10万円/10_検討中/電球_500円") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["科研費A_10万円/10_検討中/電球_500円", "科研費A_10万円/20_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: path), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// 幅でどの書類かを見分ける、1 ページの PDF を置く
    private func put(_ name: String, width: CGFloat, password: String? = nil) throws {
        let url = folder.appending(path: name)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var box = CGRect(x: 0, y: 0, width: width, height: 200)
        let options = password.map {
            [kCGPDFContextUserPassword: $0, kCGPDFContextOwnerPassword: $0] as CFDictionary
        }
        let context = try #require(CGContext(url as CFURL, mediaBox: &box, options))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
    }

    private func store(readPDF: LedgerStore.ReadPDF? = nil) async -> LedgerStore {
        let store =
            readPDF.map { LedgerStore(root: root, defaults: TemporaryDefaults(), readPDF: $0) }
            ?? LedgerStore(root: root, defaults: TemporaryDefaults())
        await store.refresh()
        return store
    }

    /// 出した画面の記録
    private final class Shown {
        var omitted: [[String]] = []
        var widths: [[CGFloat]] = []
    }

    private func print(
        _ item: FolderPath = bulb, in store: LedgerStore, sheets: SheetPresenter? = nil, agrees: Bool = true,
        opens: Bool = true
    ) async -> Shown {
        let shown = Shown()
        let sheets = sheets ?? SheetPresenter { store }
        await sheets.printPDFs(of: item) {
            #expect(!sheets.canOpen)
            shown.omitted.append($0.omitted)
            return agrees
        } show: { pdfs in
            #expect(!sheets.canOpen)
            let document = pdfs.bundle.document
            shown.widths.append(
                (0..<document.pageCount).compactMap { document.page(at: $0)?.bounds(for: .mediaBox).width })
            return opens
        }
        return shown
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("中のフォルダの分も含めて、一覧の順に 1 つの印刷画面にまとめる。確認は出さない")
    func prints() async throws {
        try put("10_納品書.pdf", width: 110)
        try put("2_請求書.pdf", width: 102)
        try put("5_見積/a.pdf", width: 105)
        try Data("メモ".utf8).write(to: folder.appending(path: "メモ.txt"))
        let store = await store()
        let sheets = SheetPresenter { store }
        let shown = await print(in: store, sheets: sheets)
        #expect(shown.omitted.isEmpty)
        #expect(shown.widths == [[102, 105, 110]])
        #expect(store.problem == nil)
        #expect(store.gathering == nil)
        #expect(sheets.canOpen)
    }

    @Test("入らない PDF があれば、印刷する前に名前と理由を出す。断ったら印刷しない", arguments: [true, false])
    func omits(agrees: Bool) async throws {
        try put("1.pdf", width: 101)
        try put("2.pdf", width: 102, password: "a")
        try Data("壊れている".utf8).write(to: folder.appending(path: "3.pdf"))
        try put("4.pdf", width: 104)
        let shown = await print(in: await store(), agrees: agrees)
        try #require(shown.omitted.count == 1)
        #expect(shown.omitted[0].count == 2)
        #expect(shown.omitted[0][0].contains("「2.pdf」には、パスワード"))
        #expect(shown.omitted[0][1].contains("「3.pdf」は、壊れているか"))
        #expect(shown.widths == (agrees ? [[101, 104]] : []))
    }

    @Test("取得できない PDF も、入らないものとして出す")
    func notDownloaded() async throws {
        try put("1.pdf", width: 101)
        try put("2.pdf", width: 102)
        let store = await store { url in
            if url.lastPathComponent == "2.pdf" { throw DocumentProblem.notDownloaded }
            return try Data(contentsOf: url)
        }
        let shown = await print(in: store)
        #expect(shown.omitted == [["「2.pdf」を取得できません。接続を確かめてください"]])
        #expect(shown.widths == [[101]])
    }

    @Test("PDF が無い、どれも開けない、案件が見つからないときは、画面を出さずに理由を出す")
    func nothingToPrint() async throws {
        let store = await store()
        let none = await print(in: store)
        #expect(none.widths.isEmpty)
        #expect(store.problem == "「電球_500円」の中に PDF がありません")

        try put("1.pdf", width: 101, password: "a")
        let locked = await print(in: store)
        #expect(locked.omitted.isEmpty && locked.widths.isEmpty)
        #expect(store.problem?.contains("印刷できる PDF がありません\n「1.pdf」には、パスワード") == true)

        let missing = await print(FolderPath(["科研費A_10万円", "10_検討中", "無い案件"]), in: store)
        #expect(missing.widths.isEmpty)
        #expect(store.problem?.contains("「無い案件」が見つからない") == true)
    }

    @Test("印刷画面を開けなければ、理由を出す")
    func panelFails() async throws {
        try put("1.pdf", width: 101)
        let store = await store()
        let sheets = SheetPresenter { store }
        _ = await print(in: store, sheets: sheets, opens: false)
        #expect(store.problem?.contains("印刷画面を開けません") == true)
        #expect(sheets.canOpen)
    }

    @Test("取得が止まってもやめられ、後から届いても印刷しない。待つ間に、重ねては始めない")
    func stops() async throws {
        try put("1.pdf", width: 101)
        let gate = DispatchSemaphore(value: 0)
        let reads = Mutex(0)
        let store = await store { url in
            reads.withLock { $0 += 1 }
            gate.wait()
            return try Data(contentsOf: url)
        }
        let stopped = Task { await print(in: store).widths }
        try await wait { store.gathering?.isSlow == true }
        #expect(await print(in: store).widths.isEmpty)
        #expect(reads.withLock { $0 } == 1)
        store.stopGathering()
        #expect(store.gathering == nil)

        // やめた後は、前のものが止まったままでも始められる
        let again = Task { await print(in: store).widths }
        try await wait { reads.withLock { $0 } == 2 }
        gate.signal()
        gate.signal()
        #expect(await stopped.value.isEmpty)
        #expect(await again.value == [[101]])
        #expect(store.problem == nil)
    }

    @Test("集めている間に、ほかの画面を開いていたら重ねない。別のフォルダを選び直していたら、何も出さない")
    func interrupted() async throws {
        try put("1.pdf", width: 101)
        let gate = DispatchSemaphore(value: 0)
        let store = await store { url in
            gate.wait()
            return try Data(contentsOf: url)
        }
        let sheets = SheetPresenter { store }
        let first = Task { await print(in: store, sheets: sheets).widths }
        try await wait { store.gathering != nil }
        sheets.open(.root)
        gate.signal()
        #expect(await first.value.isEmpty)
        #expect(store.problem?.contains("ほかの画面を開いていた") == true)
        #expect(sheets.filePicker == .root)

        var current = store
        let replaced = SheetPresenter { current }
        let second = Task { await print(in: store, sheets: replaced).widths }
        try await wait { store.gathering != nil }
        current = LedgerStore(root: nil, defaults: TemporaryDefaults())
        gate.signal()
        #expect(await second.value.isEmpty)
        #expect(store.problem == nil && current.problem == nil)
    }
}
