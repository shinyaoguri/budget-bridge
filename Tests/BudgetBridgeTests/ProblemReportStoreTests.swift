import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで操作を失敗させ、報告に何が残るかを見る
@MainActor @Suite final class ProblemReportStoreTests {
    /// 報告に出てはいけない文字。予算・案件・書類・メモ・場所のすべての名前に入れる
    private static let secret = "ひみつ"
    private static let stage = FolderPath(["ひみつ予算_987654円", "10_検討中"])
    private static let item = FolderPath(["ひみつ予算_987654円", "10_検討中", "ひみつ電球_4321円"])

    private let base: URL
    private let root: URL
    private let undoManager = UndoManager()

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "ひみつ-\(UUID().uuidString)")
        root = base.appending(path: "ひみつ研究費")
        for path in ["10_検討中/ひみつ電球_4321円", "20_発注済"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "ひみつ予算_987654円/\(path)"), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func store(
        scan: @escaping LedgerStore.Scan = { try FolderScanner.scan($0, fetching: $1) },
        moveFolder: @escaping LedgerStore.MoveFolder = { try FolderWriter.move($0, to: $1) },
        readMemo: @escaping LedgerStore.ReadMemo = { try FolderScanner.memo(in: $0) }
    ) async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "ProblemReportStoreTests-\(UUID().uuidString)"))
        let store = LedgerStore(
            defaults: defaults, scan: scan, moveFolder: moveFolder, readMemo: readMemo,
            trash: { try FileManager.default.removeItem(at: $0) })
        store.undoManager = undoManager
        await store.choose(root)
        return store
    }

    /// 名前・金額・場所を、文にも URL にも含まない
    private func expectNoSecrets(_ store: LedgerStore, _ location: SourceLocation = #_sourceLocation) throws {
        let report = store.problemReport(version: "0.5.0")
        let url = try #require(report.url?.absoluteString.removingPercentEncoding)
        for text in [report.text, url] {
            for word in [Self.secret, "987654", "4321", "電球", base.path, NSUserName()] {
                #expect(!text.contains(word), sourceLocation: location)
            }
        }
    }

    private nonisolated static func fault(_ path: String) -> NSError {
        NSError(
            domain: NSCocoaErrorDomain, code: 512,
            userInfo: [
                NSLocalizedDescriptionKey: "「\(path)」を変えられません", NSFilePathErrorKey: path,
                NSUnderlyingErrorKey: POSIXError(.ENOSPC) as NSError,
            ])
    }

    @Test("案件の移動の失敗を、種類と番号だけで残す。件数は出し、名前は出さない")
    func move() async throws {
        let store = try await store(moveFolder: { source, _ in throw Self.fault(source.path) })
        await store.move(Self.item, to: Board.Column.ID(name: "発注済"))
        // 画面には、これまでどおり理由を出す
        #expect(store.problem?.contains(Self.secret) == true)
        #expect(
            store.recentFailures.map(\.text) == [
                "案件の移動: その他 (NSCocoaErrorDomain 512 ← NSPOSIXErrorDomain 28)"
            ])
        #expect(store.problemReport().text.contains("予算 1 / 案件 1 / "))
        try expectNoSecrets(store)
    }

    @Test("書類の名前が入る失敗も、名前を捨てて残す")
    func document() async throws {
        let store = try await store()
        let source = base.appending(path: "ひみつ請求書.pdf")
        let folder = Self.item.components.reduce(root) { $0.appending(path: $1) }
        for url in [source, folder.appending(path: "ひみつ控え.pdf")] { try Data("a".utf8).write(to: url) }
        await store.addDocuments([source], to: Self.item)
        #expect(store.problem?.contains("ひみつ控え.pdf") == true)
        #expect(store.recentFailures.map(\.text) == ["書類の追加: 同じ書類が入っている"])
        try expectNoSecrets(store)
    }

    @Test("メモの保存と読み取りの失敗を残し、メモの中身は出さない")
    func memo() async throws {
        let isBroken = Mutex(false)
        let store = try await store(readMemo: {
            if isBroken.withLock({ $0 }) { throw Self.fault($0.path) }
            return try FolderScanner.memo(in: $0)
        })
        store.selectedCase = Self.item
        await store.readMemo()
        store.updateEdit(try #require(store.edit).id) { $0.memo.edit?.draft.body = "ひみつの文" }
        let folder = root.appending(path: Self.item.components.joined(separator: "/")).path
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
        await store.saveMemo()
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder)
        #expect(store.problem == FolderWriteError.notPermitted.memoMessage)
        #expect(store.recentFailures.map(\.text) == ["メモの保存: 権限が無い"])

        isBroken.withLock { $0 = true }
        await store.readMemo()
        #expect(store.recentFailures.first?.text.hasPrefix("メモの読み取り: その他 (NSCocoaErrorDomain 512") == true)
        try expectNoSecrets(store)
    }

    @Test("読み直しが繰り返し失敗しても 1 つにまとめ、フォルダを選び直したら忘れる")
    func read() async throws {
        let isBroken = Mutex(true)
        let store = try await store(scan: {
            if isBroken.withLock({ $0 }) { throw Self.fault($0.path) }
            return try FolderScanner.scan($0, fetching: $1)
        })
        await store.refresh()
        await store.refresh()
        #expect(store.failure?.contains(Self.secret) == true)
        #expect(store.recentFailures.count == 1)
        #expect(store.recentFailures.first?.text.hasPrefix("フォルダの読み取り: その他") == true)
        try expectNoSecrets(store)

        isBroken.withLock { $0 = false }
        await store.choose(root)
        #expect(store.recentFailures.isEmpty)
    }

    @Test("変更を始める前に断ったものは、不具合として残さない")
    func refusal() async throws {
        let store = try await store()
        await store.move(FolderPath(["ひみつ予算_987654円", "10_検討中", "無い案件"]), to: Board.Column.ID(name: "発注済"))
        #expect(store.recentFailures.isEmpty)
    }
}
