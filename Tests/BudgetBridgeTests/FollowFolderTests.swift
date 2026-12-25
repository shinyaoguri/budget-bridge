import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Synchronization
import Testing

@testable import BudgetBridge

/// フォルダの変更の知らせを受けて、読み直すか
@MainActor @Suite struct FollowFolderTests {
    /// 読むたびに中身の件名が変わる、偽のフォルダ
    private final class Folder: Sendable {
        let title = Mutex("電球")
        let reads = Mutex(0)
        /// `true` の間、次の読み取りを `gate` が開くまで待たせる
        let isHeld = Mutex(false)
        let gate = DispatchSemaphore(value: 0)

        func scan() -> FolderScan {
            let title = title.withLock(\.self)
            reads.withLock { $0 += 1 }
            if isHeld.withLock({ held in
                defer { held = false }
                return held
            }) {
                gate.wait()
            }
            let root = FolderNode.folder(
                "研究費",
                [
                    .folder(
                        "科研費A_10万円",
                        [.folder("20_発注済", [.folder("\(title)_500円")]), .folder("80_完了")])
                ])
            return FolderScan(ledger: Ledger.read(root: root), urls: [:])
        }
    }

    private let folder = Folder()
    private let store: LedgerStore
    private let send: AsyncStream<Void>.Continuation

    init() throws {
        let (changes, send) = AsyncStream<Void>.makeStream()
        let folder = folder
        self.send = send
        store = Self.store(root: URL(filePath: "/ダミー/研究費"), folder, changes)
    }

    private static func store(root: URL?, _ folder: Folder, _ changes: AsyncStream<Void>) -> LedgerStore {
        LedgerStore(
            root: root, defaults: TemporaryDefaults(), scan: { _, _ in folder.scan() },
            watch: { _ in changes })
    }

    private var titles: [String]? { store.ledger?.budgets.flatMap(\.cases).map(\.name.title) }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("フォルダが変わったと知らされたら、読み直して出す")
    func rereads() async throws {
        await store.refresh()
        let following = Task { await store.followFolder(isActive: { true }) }
        folder.title.withLock { $0 = "本棚" }
        send.yield()
        try await wait { titles == ["本棚"] }
        send.finish()
        await following.value
    }

    @Test("読んでいる途中に変わったら、読み終えてからもう一度読む")
    func rereadsAfterCurrentRead() async throws {
        await store.refresh()
        let following = Task { await store.followFolder(isActive: { true }) }
        let before = folder.reads.withLock(\.self)
        folder.isHeld.withLock { $0 = true }
        let reading = Task { await store.refresh() }
        try await wait { folder.reads.withLock(\.self) == before + 1 }

        // 読み終える前に知らせを使い切らせる
        folder.title.withLock { $0 = "本棚" }
        send.yield()
        send.finish()
        await following.value
        #expect(folder.reads.withLock(\.self) == before + 1)

        folder.gate.signal()
        await reading.value
        try await wait { titles == ["本棚"] }
        #expect(folder.reads.withLock(\.self) == before + 2)
    }

    @Test("背面にいる間は読まない")
    func staysQuietInBackground() async throws {
        await store.refresh()
        let before = folder.reads.withLock(\.self)
        send.yield()
        send.finish()
        await store.followFolder(isActive: { false })
        try await Task.sleep(for: .milliseconds(100))
        #expect(folder.reads.withLock(\.self) == before)
    }

    @Test("フォルダを選んでいなければ、何もせずに終わる")
    func needsRoot() async {
        let store = Self.store(root: nil, folder, AsyncStream { $0.finish() })
        await store.followFolder(isActive: { true })
        #expect(folder.reads.withLock(\.self) == 0)
    }
}
