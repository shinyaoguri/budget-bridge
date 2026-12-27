import BudgetBridgeCore
import Foundation
import Observation
import Synchronization
import Testing

@testable import BudgetBridge
@testable import BudgetBridgeFiles

/// 開いた案件の中の書類の一覧。取得を待って止まる場合は、読み取りを差し替えて試す
@MainActor @Suite struct CaseFilesTests {
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])
    private static let tool = FolderPath(["科研費A_10万円", "10_検討中", "工具_800円"])

    private func store(listFiles: @escaping LedgerStore.ListFiles) async -> LedgerStore {
        let root = FolderNode.folder(
            "研究費",
            [
                .folder(
                    "科研費A_10万円",
                    [.folder("10_検討中", [.folder("電球_500円"), .folder("工具_800円")]), .folder("80_完了")])
            ])
        let ledger = Ledger.read(root: root)
        let urls = Dictionary(uniqueKeysWithValues: ledger.cards.map { ($0.id, Self.url($0.id)) })
        let store = LedgerStore(
            root: URL(filePath: "/ダミー/研究費"), defaults: TemporaryDefaults(),
            scan: { _, _ in FolderScan(ledger: ledger, urls: urls) }, listFiles: listFiles)
        await store.refresh()
        store.selectedCase = Self.bulb
        return store
    }

    nonisolated private static func url(_ path: FolderPath) -> URL {
        URL(filePath: "/ダミー/研究費/" + path.components.joined(separator: "/"), directoryHint: .isDirectory)
    }

    nonisolated private static func file(_ name: String, in folder: URL) -> CaseFile {
        CaseFile(url: folder.appending(component: name), name: name, isFolder: false)
    }

    private func names(_ store: LedgerStore) throws -> [String]? { try store.files?.get().map(\.name) }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("開いた案件の書類を出す。読めなければ理由を残し、次に読めたら替える")
    func reads() async throws {
        let isBroken = Mutex(true)
        let store = await store { folder in
            if isBroken.withLock({ $0 }) { throw CocoaError(.fileReadNoPermission) }
            return [Self.file("請求書.pdf", in: folder)]
        }
        #expect(store.files == nil)
        await store.readFiles()
        #expect(throws: CocoaError.self) { try names(store) }
        isBroken.withLock { $0 = false }
        await store.readFiles()
        #expect(try names(store) == ["請求書.pdf"])
    }

    @Test("入力を打っても、変わるのは詳細だけにする。打ち始めたときだけ、保存していない入力があることを伝える")
    func typing() async throws {
        let store = await store { _ in [] }
        store.budgetSelection = .budget(Self.bulb.parent.parent)
        let id = try #require(store.edit).id
        /// 詳細の外の画面が読むもの
        func isRedrawn(by change: () -> Void) -> Bool {
            let isChanged = Mutex(false)
            withObservationTracking {
                _ = (store.selectedCase, store.isShowingEdit, store.openedCase)
            } onChange: {
                isChanged.withLock { $0 = true }
            }
            change()
            return isChanged.withLock { $0 }
        }
        #expect(isRedrawn { store.updateEdit(id) { $0.draft.title = "電" } })
        #expect(store.openedCase?.hasUnsavedInput == true)
        #expect(!isRedrawn { store.updateEdit(id) { $0.draft.title = "電池" } })
        #expect(store.shownEdit?.draft.title == "電池")
        #expect(isRedrawn { store.discardInput() })
        #expect(store.openedCase?.hasUnsavedInput == false)
        #expect(isRedrawn { store.selectedCase = nil })
        #expect(!store.isShowingEdit)
    }

    @Test("読み取りが終わるまで、同じ案件を重ねて読まない。待っている間に頼まれた分は、終わってから 1 度だけ読む")
    func doesNotOverlap() async throws {
        let gate = DispatchSemaphore(value: 0)
        let reads = Mutex(0)
        let store = await store { folder in
            let count = reads.withLock {
                $0 += 1
                return $0
            }
            gate.wait()
            return [Self.file("\(count).pdf", in: folder)]
        }
        let first = Task { await store.readFiles() }
        try await wait { reads.withLock { $0 } == 1 }
        // 重ねて読むと、ここで止まったままになる
        for _ in 1...3 { await store.readFiles() }
        #expect(reads.withLock { $0 } == 1)
        gate.signal()
        gate.signal()
        await first.value
        #expect(reads.withLock { $0 } == 2)
        #expect(try names(store) == ["2.pdf"])
    }

    @Test("待っている間に別の案件を開いたら、前の案件の書類を出さない")
    func openedAnother() async throws {
        let gate = DispatchSemaphore(value: 0)
        let reads = Mutex(0)
        let bulb = Self.url(Self.bulb)
        let store = await store { folder in
            reads.withLock { $0 += 1 }
            if folder == bulb { gate.wait() }
            return [Self.file(folder.lastPathComponent + ".pdf", in: folder)]
        }
        let first = Task { await store.readFiles() }
        try await wait { reads.withLock { $0 } == 1 }
        store.selectedCase = Self.tool
        // 止まっている案件があっても、別の案件は読める
        await store.readFiles()
        #expect(try names(store) == ["工具_800円.pdf"])
        gate.signal()
        await first.value
        #expect(try names(store) == ["工具_800円.pdf"])
        store.selectedCase = Self.bulb
        #expect(store.files == nil)
    }
}
