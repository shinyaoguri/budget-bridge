import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 本物のフォルダを変えて、知らせが届くかを見る
@Suite final class FolderWatcherTests {
    private let root: URL
    private let manager = FileManager.default

    init() throws {
        root = manager.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)/研究費")
        try manager.createDirectory(
            at: root.appending(path: "科研費A_10万円/20_発注済/電球_500円"), withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

    /// 監視が始まるまでの変更は届かないので、届くまで変え続ける
    private func isNotified(in folder: URL, of change: @escaping @Sendable (Int) throws -> Void) async throws
        -> Bool
    {
        try await withThrowingTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await _ in FolderWatcher.changes(in: folder) { return true }
                return false
            }
            group.addTask {
                for count in 0..<60 {
                    try await Task.sleep(for: .milliseconds(500))
                    try change(count)
                }
                return false
            }
            defer { group.cancelAll() }
            return try await group.next() ?? false
        }
    }

    @Test("深いところの改名と、メモの書き換えを知らせる", arguments: [true, false])
    func notifies(isRename: Bool) async throws {
        let stage = root.appending(path: "科研費A_10万円/20_発注済")
        let found = try await isNotified(in: root) { count in
            let names = ["電球_500円", "電球_600円"]
            let (old, new) = (names[count % 2], names[(count + 1) % 2])
            if isRename {
                try FileManager.default.moveItem(
                    at: stage.appending(path: old), to: stage.appending(path: new))
            } else {
                try Data("購入先: Acme \(count)".utf8).write(to: stage.appending(path: "電球_500円/メモ.txt"))
            }
        }
        #expect(found)
    }

    @Test("リンクを選んでも、リンク先の変更を知らせる")
    func followsLink() async throws {
        let link = root.deletingLastPathComponent().appending(path: "リンク")
        try manager.createSymbolicLink(at: link, withDestinationURL: root)
        let root = root
        #expect(
            try await isNotified(in: link) { count in
                try FileManager.default.createDirectory(
                    at: root.appending(path: "予算\(count)"), withIntermediateDirectories: false)
            })
    }

    @Test("変えなければ知らせず、待つのをやめると終わる")
    func staysQuiet() async throws {
        // 作ったばかりのフォルダの変更が、遅れて届くのを避ける
        try await Task.sleep(for: .seconds(2))
        let root = root
        let watching = Task {
            var count = 0
            for await _ in FolderWatcher.changes(in: root) { count += 1 }
            return count
        }
        try await Task.sleep(for: .seconds(1))
        // 読むだけでは知らせない。知らせると、読み直しが止まらなくなる
        for _ in 0..<3 { _ = try FolderScanner.scan(root, fetching: true) }
        try await Task.sleep(for: .seconds(2))
        watching.cancel()
        #expect(await watching.value == 0)
    }
}
