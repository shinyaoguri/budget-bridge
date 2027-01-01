import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// アプリの外で `mv` して、一覧と残額から消えた取引に気付けるか。本物のフォルダで試す
@MainActor @Suite final class MovedOutsideTests {
    private let root: URL
    private let store: LedgerStore
    private static let budget = "科研費A_10万円"

    init() async throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["20_発注済/電球_500円", "80_完了/電球_500円"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "\(Self.budget)/\(path)"), withIntermediateDirectories: true)
        }
        store = LedgerStore(root: root, defaults: TemporaryDefaults())
        await store.refresh()
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func mv(_ source: String, _ destination: String) throws {
        let base = root.appending(path: Self.budget)
        let move = try Process.run(
            URL(filePath: "/bin/mv"),
            arguments: [base.appending(path: source).path, base.appending(path: destination).path])
        move.waitUntilExit()
        try #require(move.terminationStatus == 0)
    }

    private func rows() throws -> [Notices.Row] {
        Notices(ledger: try #require(store.ledger), scope: FolderPath()).reviews
    }

    @Test("空の取引を無い段階へ移すと、元の名前と一緒に知らせ、元に戻すと消える")
    func caseReadAsStage() async throws {
        try mv("20_発注済/電球_500円", "25_受取済")
        await store.refresh()
        await store.refresh()
        let row = try #require(try rows().first)
        #expect(try rows().count == 1)
        #expect(row.path == FolderPath([Self.budget, "25_受取済"]))
        #expect(row.message?.contains("電球_500円") == true)
        #expect(row.action == nil)

        try mv("25_受取済", "20_発注済/電球_500円")
        await store.refresh()
        #expect(!(try rows().contains { $0.path == row.path }))
    }

    @Test("同じ名前の取引の中に入った取引を知らせ、対象外にすると消える")
    func caseInsideCase() async throws {
        try mv("20_発注済/電球_500円", "80_完了/電球_500円")
        await store.refresh()
        let inner = FolderPath([Self.budget, "80_完了", "電球_500円", "電球_500円"])
        #expect(try rows().map(\.path) == [inner])
        #expect(try rows().map(\.action) == [.exclude])

        await store.setExcluded(true, inner)
        #expect(store.problem == nil)
        // 読み直しの終わりは待たない
        let deadline = ContinuousClock.now + .seconds(30)
        while try !rows().isEmpty {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(store.ledger?.excluded.map(\.name) == ["_電球_500円"])
    }
}
