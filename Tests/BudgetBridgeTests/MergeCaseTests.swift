import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、画面から取引をまとめる
@MainActor @Suite final class MergeCaseTests {
    private let base: URL
    private let root: URL
    private let bin: URL
    private let undoManager = UndoManager()
    nonisolated private static let receipt = FolderPath(["科研費A_10万円", "10_(未整理)", "領収書_300円"])
    nonisolated private static let bulb = FolderPath(["科研費A_10万円", "20_発注済", "電球_500円"])

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        root = base.appending(path: "研究費")
        bin = base.appending(path: "ゴミ箱")
        for folder in [url(Self.receipt), url(Self.bulb), bin] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("領収".utf8).write(to: url(Self.receipt).appending(path: "領収書.pdf"))
        try Data("受信日: 2026-12-22\n".utf8).write(to: url(Self.receipt).appending(path: "メモ.txt"))
        try Data("購入先: Acme\n".utf8).write(to: url(Self.bulb).appending(path: "メモ.txt"))
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func url(_ path: FolderPath) -> URL { path.components.reduce(root) { $0.appending(path: $1) } }

    private func store() async -> LedgerStore {
        let bin = bin
        let store = LedgerStore(
            root: root, defaults: TemporaryDefaults(),
            trash: { try FileManager.default.moveItem(at: $0, to: bin.appending(path: UUID().uuidString)) })
        store.undoManager = undoManager
        await store.refresh()
        store.budgetSelection = .budget(FolderPath(["科研費A_10万円"]))
        return store
    }

    private func names(_ path: FolderPath) throws -> Set<String> {
        Set(
            try FileManager.default.contentsOfDirectory(atPath: url(path).path)
                .map(\.precomposedStringWithCanonicalMapping))
    }

    /// 画面に出ている取引
    private func shown(_ store: LedgerStore) -> Set<FolderPath> { Set(store.ledger?.cards.map(\.id) ?? []) }

    private func wait(until condition: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while try !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("まとめると 1 つの取引になり、まとめる先の詳細が開く。名前は変わらない")
    func merge() async throws {
        let store = await store()
        store.selectedCase = Self.receipt
        #expect(try await store.merge(Self.receipt, into: Self.bulb).isEmpty)
        try await wait { shown(store) == [Self.bulb] }
        #expect(try names(Self.bulb) == ["領収書.pdf", "メモ.txt"])
        #expect(store.shownEdit?.card.id == Self.bulb)
        #expect(store.shownEdit?.isMissing == false)
        #expect(store.problem == nil)
        #expect(store.notice == nil)
        await store.readMemo()
        #expect(store.edit?.memo.edit?.base == "購入先: Acme\n受信日: 2026-12-22\n")
    }

    @Test("⌘Z 1 回で 2 つの取引に戻り、やり直すとまたまとまる")
    func undo() async throws {
        let store = await store()
        _ = try await store.merge(Self.receipt, into: Self.bulb)
        try await wait { shown(store) == [Self.bulb] }
        #expect(undoManager.undoActionName == "取引のまとめ")

        undoManager.undo()
        try await wait { shown(store) == [Self.receipt, Self.bulb] }
        #expect(try names(Self.receipt) == ["領収書.pdf", "メモ.txt"])
        #expect(try names(Self.bulb) == ["メモ.txt"])
        #expect(store.problem == nil)

        undoManager.redo()
        try await wait { shown(store) == [Self.bulb] }
        undoManager.undo()
        try await wait { shown(store) == [Self.receipt, Self.bulb] }
        #expect(store.problem == nil)
    }

    @Test("まとめた後に中が変わっていれば、⌘Z は何も変えずに知らせる")
    func undoAfterChange() async throws {
        let store = await store()
        _ = try await store.merge(Self.receipt, into: Self.bulb)
        try Data("新".utf8).write(to: url(Self.bulb).appending(path: "新しい.pdf"))
        undoManager.undo()
        try await wait { store.problem != nil }
        #expect(store.problem == FolderWriteError.notEmpty.message(for: .separate))
        #expect(try names(Self.bulb) == ["領収書.pdf", "メモ.txt", "新しい.pdf"])
        #expect(!FileManager.default.fileExists(atPath: url(Self.receipt).path))
    }

    @Test("どちらかの取引に保存していない入力があれば、まとめずに理由を返す", arguments: [receipt, bulb])
    func unsaved(item: FolderPath) async throws {
        let store = await store()
        store.selectedCase = item
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "机" }
        await #expect(throws: ChangeRefusal.self) { try await store.merge(Self.receipt, into: Self.bulb) }
        #expect(try names(Self.receipt) == ["領収書.pdf", "メモ.txt"])
        #expect(!undoManager.canUndo)
        #expect(store.edit?.draft.title == "机")
    }

    @Test("まとめる先がほかで無くなっていれば、理由を返し、元の取引を残す")
    func missingTarget() async throws {
        let store = await store()
        try FileManager.default.removeItem(at: url(Self.bulb))
        await #expect(throws: ChangeRefusal(message: FolderWriteError.sourceMissing.message(for: .merge))) {
            try await store.merge(Self.receipt, into: Self.bulb)
        }
        #expect(try names(Self.receipt) == ["領収書.pdf", "メモ.txt"])
        #expect(!undoManager.canUndo)
    }

    private func overlap(_ source: String, _ target: String, stage: String = "20_発注済") throws -> CaseOverlap {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder(
                        "科研費A_10万円",
                        [
                            .folder("10_(未整理)", [.folder(source)]), .folder(stage, [.folder(target)]),
                            .folder("80_完了"),
                        ])
                ]))
        let cards = ledger.cards
        return CaseOverlap(
            source: try #require(cards.first { $0.folderName == source }),
            target: try #require(cards.first { $0.folderName == target }))
    }

    @Test("重ねたとき、失う金額があるときだけ、金額が違うと知らせる")
    func overlapText() throws {
        let other = try overlap("2026-12-20_領収書_300円_#展示", "電球_500円")
        #expect(other.title(.shown) == "金額が違います。「領収書」を「電球」にまとめますか？")
        #expect(other.message(.shown).contains("まとめる取引: 300円\nまとめる先: 500円"))
        #expect(other.message(.shown).contains("日付 2026-12-20、ラベル #展示は引き継ぎません"))
        #expect(other.otherStage?.name == "発注済")

        for (source, target) in [("領収書_500円", "電球_500円"), ("領収書", "電球_500円")] {
            let same = try overlap(source, target)
            #expect(same.title(.shown) == "「領収書」を「電球」にまとめますか？")
            #expect(!same.message(.shown).contains("引き継ぎません"))
        }
        #expect(try overlap("領収書_300円", "電球").hasOtherAmount)
    }

    @Test("重ねてまとめる。できなければ、理由を帯に出す")
    func mergeOverlap() async throws {
        let store = await store()
        let cards = try #require(store.ledger?.cards)
        let overlap = CaseOverlap(
            source: try #require(cards.first { $0.id == Self.receipt }),
            target: try #require(cards.first { $0.id == Self.bulb }))
        await store.merge(overlap)
        try await wait { shown(store) == [Self.bulb] }
        #expect(store.problem == nil)
        await store.merge(overlap)
        #expect(store.problem == FolderWriteError.sourceMissing.message(for: .merge))
    }

    @Test("読めないメモを別のファイルとして残したら、そのことを知らせる")
    func separateMemo() async throws {
        try Data([0x83, 0x81]).write(to: url(Self.receipt).appending(path: "メモ.txt"))
        let store = await store()
        let messages = try await store.merge(Self.receipt, into: Self.bulb)
        #expect(messages.count == 1)
        #expect(messages.first?.contains("メモ 2.txt") == true)
        #expect(try names(Self.bulb) == ["領収書.pdf", "メモ.txt", "メモ 2.txt"])
    }
}
