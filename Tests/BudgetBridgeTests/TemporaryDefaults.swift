import Foundation
import Testing

/// テスト用の設定。使い終わって解放されると、設定もファイルも消える。
///
/// 名前で作ると `~/Library/Preferences` にファイルが残るので、一時フォルダの中の場所を名前として渡し、そこへ書かせる。
/// テストが途中で落ちて片付かなくても、Mac の設定の一覧には出ない
final class TemporaryDefaults: UserDefaults, @unchecked Sendable {
    let folder: URL
    private let suite: String

    init() {
        folder = FileManager.default.temporaryDirectory
            .appending(path: "BudgetBridge-defaults-\(UUID().uuidString)")
        suite = folder.appending(path: "settings").path
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        super.init(suiteName: suite)!
    }

    deinit {
        removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: folder)
    }
}

@Suite struct TemporaryDefaultsTests {
    @Test("使っている間は書いた値を別の口からも読め、使い終わると、設定もファイルも残らない")
    func leavesNothing() throws {
        var defaults: TemporaryDefaults? = TemporaryDefaults()
        let folder = try #require(defaults?.folder)
        let suite = folder.appending(path: "settings").path
        defaults?.set("値", forKey: "項目")
        #expect(UserDefaults(suiteName: suite)?.string(forKey: "項目") == "値")
        #expect(FileManager.default.fileExists(atPath: folder.path))

        defaults = nil
        #expect(UserDefaults(suiteName: suite)?.string(forKey: "項目") == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test("ほかのテストの設定と混ざらない")
    func isSeparate() {
        let (one, other) = (TemporaryDefaults(), TemporaryDefaults())
        one.set("値", forKey: "項目")
        #expect(other.string(forKey: "項目") == nil)
    }
}
