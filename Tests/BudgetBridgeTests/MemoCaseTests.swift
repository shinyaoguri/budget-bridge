import AppKit
import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、開いた案件のメモを読み書きする
@MainActor @Suite final class MemoCaseTests {
    private let root: URL
    private let undoManager = UndoManager()
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])
    private static let tool = FolderPath(["科研費A_10万円", "10_検討中", "工具_800円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["10_検討中/電球_500円", "10_検討中/工具_800円", "20_発注済", "80_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
        try write("種別: 消耗品\n\n文\n")
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func memo(_ item: String = "電球_500円", in stage: String = "10_検討中") -> URL {
        root.appending(path: "科研費A_10万円/\(stage)/\(item)/メモ.txt")
    }

    private func write(_ text: String) throws { try Data(text.utf8).write(to: memo()) }
    private func written(_ item: String = "電球_500円") throws -> String {
        try String(contentsOf: memo(item), encoding: .utf8)
    }

    private func store(
        readMemo: @escaping LedgerStore.ReadMemo = { try FolderScanner.memo(in: $0) }
    ) async throws -> LedgerStore {
        let defaults = TemporaryDefaults()
        let store = LedgerStore(
            root: root, defaults: defaults, readMemo: readMemo,
            trash: { try FileManager.default.removeItem(at: $0) })
        store.undoManager = undoManager
        await store.refresh()
        store.selectedCase = Self.bulb
        return store
    }

    private func edit(_ store: LedgerStore, body: String) throws {
        store.updateEdit(try #require(store.edit).id) { $0.memo.edit?.draft.body = body }
    }

    private func draft(_ store: LedgerStore) -> String? { store.edit?.memo.edit?.draft.text }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("一覧はメモを読まずに出し、開いた案件のメモだけを読む")
    func readsOnlyOpened() async throws {
        let read = Mutex<[String]>([])
        let store = try await store {
            let name = $0.lastPathComponent.precomposedStringWithCanonicalMapping
            read.withLock { $0.append(name) }
            return try FolderScanner.memo(in: $0)
        }
        #expect(store.ledger?.cards.count == 2)
        #expect(read.withLock { $0 } == [])
        await store.readMemo()
        #expect(read.withLock { $0 } == ["電球_500円"])
        #expect(draft(store) == "種別: 消耗品\n\n文\n")
    }

    @Test("保存すると、直したところだけが変わる")
    func save() async throws {
        let store = try await store()
        store.problem = "前の失敗"
        await store.readMemo()
        try edit(store, body: "書き直した文\n")
        await store.saveMemo()
        #expect(try written() == "種別: 消耗品\n\n書き直した文\n")
        #expect(store.edit?.hasUnsavedInput == false)
        #expect(store.edit?.memo.edit?.isSaving == false)
        #expect(store.problem == nil)
        #expect(!undoManager.canUndo)
    }

    @Test("メモが無ければ、書いて保存したときに作る")
    func create() async throws {
        let store = try await store()
        store.selectedCase = Self.tool
        await store.readMemo()
        await store.saveMemo()
        #expect(!FileManager.default.fileExists(atPath: memo("工具_800円").path))
        try edit(store, body: "文")
        await store.saveMemo()
        #expect(try written("工具_800円") == "文")
    }

    @Test("編集中にほかで書き換えられていたら、上書きせず、選んでから保存できる")
    func conflict() async throws {
        let store = try await store()
        await store.readMemo()
        try edit(store, body: "自分の文")
        try write("ほかの文")
        // まだ気付いていないうちに保存する
        await store.saveMemo()
        #expect(try written() == "ほかの文")
        #expect(store.edit?.memo.edit?.conflict?.text == "ほかの文")
        #expect(draft(store) == "種別: 消耗品\n\n自分の文")
        await store.saveMemo()
        #expect(try written() == "ほかの文")

        store.updateEdit(try #require(store.edit).id) { $0.memo.edit?.keepDraft() }
        await store.saveMemo()
        #expect(try written() == "種別: 消耗品\n\n自分の文")
    }

    @Test("編集中に UTF-8 ではなくなっていたら、壊さず、入力も残す")
    func becameUnsupported() async throws {
        let store = try await store()
        await store.readMemo()
        try edit(store, body: "自分の文")
        let other = Data([0x82, 0xA0])
        try other.write(to: memo())
        await store.readMemo()
        await store.saveMemo()
        #expect(try Data(contentsOf: memo()) == other)
        #expect(store.problem?.contains("UTF-8") == true)
        #expect(draft(store) == "種別: 消耗品\n\n自分の文")
        #expect(store.edit?.memo.edit?.isSaving == false)
    }

    @Test("保存に失敗したら、入力を残して、もう一度保存できる")
    func failure() async throws {
        let store = try await store()
        await store.readMemo()
        try edit(store, body: "自分の文")
        let folder = memo().deletingLastPathComponent().path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
        await store.saveMemo()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
        #expect(store.problem == FolderWriteError.notPermitted.memoMessage)
        #expect(try written() == "種別: 消耗品\n\n文\n")
        await store.saveMemo()
        #expect(try written() == "種別: 消耗品\n\n自分の文")
    }

    @Test("保存する前に始めた読み取りの結果で、ほかで変わったと知らせない")
    func discardsStaleRead() async throws {
        let gate = DispatchSemaphore(value: 0)
        let holds = Mutex(false)
        let held = Mutex(false)
        let store = try await store {
            let found = try FolderScanner.memo(in: $0)
            if holds.withLock({
                let now = $0
                $0 = false
                return now
            }) {
                held.withLock { $0 = true }
                gate.wait()
            }
            return found
        }
        await store.readMemo()
        holds.withLock { $0 = true }
        let reading = Task { await store.readMemo() }
        try await wait { held.withLock { $0 } }
        try edit(store, body: "自分の文")
        await store.saveMemo()
        try edit(store, body: "続きの文")
        gate.signal()
        await reading.value
        #expect(store.edit?.memo.edit?.conflict == nil)
        #expect(draft(store) == "種別: 消耗品\n\n続きの文")
    }

    @Test("読んでいる間に別の案件を開いたら、前の案件のメモを混ぜない")
    func ignoresLateRead() async throws {
        let gate = DispatchSemaphore(value: 0)
        let held = Mutex(false)
        let store = try await store {
            if $0.lastPathComponent.precomposedStringWithCanonicalMapping == "電球_500円" {
                held.withLock { $0 = true }
                gate.wait()
            }
            return try FolderScanner.memo(in: $0)
        }
        let reading = Task { await store.readMemo() }
        try await wait { held.withLock { $0 } }
        store.selectedCase = Self.tool
        await store.readMemo()
        gate.signal()
        await reading.value
        #expect(draft(store) == "")
    }

    @Test("保存していないメモがあれば、別の案件を開く前に確かめる")
    func holdsSelection() async throws {
        let store = try await store()
        await store.readMemo()
        try edit(store, body: "自分の文")
        store.selectedCase = Self.tool
        #expect(store.selectedCase == Self.bulb)
        #expect(store.heldSelection == HeldSelection(item: Self.tool))
        store.discardAndSelect()
        #expect(store.selectedCase == Self.tool)
        #expect(try written() == "種別: 消耗品\n\n文\n")
    }

    @Test("保存していない入力があるときだけ、終了する前に確かめる", arguments: [true, false])
    func confirmsQuit(discards: Bool) async throws {
        let store = try await store()
        var asked: [String] = []
        let delegate = AppDelegate()
        delegate.store = { store }
        // 金額を隠している間は、名前に入った金額も出さない
        delegate.amounts = { discards ? .shown : .hidden }
        delegate.confirm = {
            asked.append($0)
            return discards
        }
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
        await store.readMemo()
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
        #expect(asked == [])

        try edit(store, body: "自分の文")
        #expect(
            delegate.applicationShouldTerminate(NSApplication.shared)
                == (discards ? .terminateNow : .terminateCancel))
        #expect(asked == [discards ? "電球_500円" : "電球_****円"])
        #expect(draft(store) == "種別: 消耗品\n\n自分の文")

        // ウィンドウを閉じるときに捨てた後は、続く終了で聞かない
        store.discardInput()
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateNow)
        #expect(asked.count == 1)
    }

    @Test("名前だけを直しているときも、終了する前に確かめる")
    func confirmsQuitForName() async throws {
        let store = try await store()
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "LED 電球" }
        let delegate = AppDelegate()
        delegate.store = { store }
        delegate.confirm = { _ in false }
        #expect(delegate.applicationShouldTerminate(NSApplication.shared) == .terminateCancel)
    }

    @Test("メモの入力の途中で案件を動かしても、入力を残し、動かした先へ保存する")
    func followsMove() async throws {
        let store = try await store()
        await store.readMemo()
        try edit(store, body: "自分の文")
        await store.move(
            Self.bulb, to: StageName(try #require(Stage(folderName: "20_発注済"))))
        try await wait { store.edit?.card.item.stage.name == "発注済" }
        await store.readMemo()
        #expect(store.edit?.memo.edit?.conflict == nil)
        await store.saveMemo()
        #expect(
            try String(contentsOf: memo(in: "20_発注済"), encoding: .utf8) == "種別: 消耗品\n\n自分の文")
    }

    // MARK: ひな形

    private func newCase(_ store: LedgerStore) throws -> NewCase {
        var new = NewCase(in: try #require(store.ledger))
        new.draft.title = "机"
        return new
    }

    @Test("ひな形があれば新しい案件に入り、元のままなら取り消せて、やり直すとまた入る")
    func template() async throws {
        try Data("購入先: \n".utf8).write(to: root.appending(path: "メモのひな形.txt"))
        let store = try await store()
        await store.readTemplate()
        try await store.create(newCase(store))
        #expect(try written("机") == "購入先: \n")
        try await wait { store.selectedCase?.name == "机" }

        undoManager.undo()
        try await wait { store.ledger?.cards.count == 2 }
        #expect(!FileManager.default.fileExists(atPath: memo("机").deletingLastPathComponent().path))
        undoManager.redo()
        try await wait { store.ledger?.cards.count == 3 }
        #expect(try written("机") == "購入先: \n")
    }

    @Test("ひな形に書き足していれば、作成を取り消さない")
    func keepsFilledTemplate() async throws {
        try Data("購入先: \n".utf8).write(to: root.appending(path: "メモのひな形.txt"))
        let store = try await store()
        await store.readTemplate()
        try await store.create(newCase(store))
        try await wait { store.selectedCase?.name == "机" }
        await store.readMemo()
        store.updateEdit(try #require(store.edit).id) { $0.memo.edit?.draft.setValue("Acme", at: 0) }
        await store.saveMemo()
        undoManager.undo()
        try await wait { store.problem != nil }
        #expect(store.problem == FolderWriteError.notEmpty.message(for: .uncreate))
        #expect(try written("机") == "購入先: Acme\n")
    }

    @Test("ひな形を読めなければ、メモなしで作る")
    func unreadableTemplate() async throws {
        let template = root.appending(path: "メモのひな形.txt")
        try Data("購入先: \n".utf8).write(to: template)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: template.path)
        let store = try await store()
        await store.readTemplate()
        #expect(store.template == .failed)
        try await store.create(newCase(store))
        #expect(!FileManager.default.fileExists(atPath: memo("机").path))
    }
}
