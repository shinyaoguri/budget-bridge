import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 本物のフォルダを一時的に作り、段階ごとの作成と取り消しを試す
@Suite final class FolderTreeTests {
    private let base: URL
    private let root: URL
    private let bin: URL
    private let manager = FileManager.default
    private let stages: [NewFolder] = ["10_検討中", "20_伺い/承認", "80_完了"].map { NewFolder($0) }

    init() throws {
        base = manager.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        root = base.appending(path: "研究費", directoryHint: .isDirectory)
        bin = base.appending(path: "ゴミ箱", directoryHint: .isDirectory)
        for folder in [root, bin] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private var budget: URL { root.appending(path: "科研費A_10万円", directoryHint: .isDirectory) }

    private func contents(of folder: URL) throws -> Set<String> {
        Set(try manager.subpathsOfDirectory(atPath: folder.path).map(\.precomposedStringWithCanonicalMapping))
    }

    /// 本当のゴミ箱の代わり
    private func trash(_ url: URL) throws {
        try manager.moveItem(at: url, to: bin.appending(path: url.lastPathComponent))
    }

    private func discard(_ children: [NewFolder]) throws {
        try FolderWriter.discard(budget, containing: children, trash: trash)
    }

    @Test("中のフォルダごと作り、そのままならゴミ箱へ移せる")
    func createAndDiscard() throws {
        try FolderWriter.create(budget, containing: stages)
        let expected: Set = [
            "科研費A_10万円", "科研費A_10万円/10_検討中", "科研費A_10万円/20_伺い:承認", "科研費A_10万円/80_完了",
        ]
        #expect(try contents(of: root) == expected)
        // Finder で開くと作られる
        try Data().write(to: budget.appending(path: ".DS_Store"))
        try discard(stages)
        #expect(try contents(of: root).isEmpty)
        #expect(try contents(of: bin) == expected.union(["科研費A_10万円/.DS_Store"]))
    }

    @Test("何階層でも作れる")
    func nested() throws {
        let period = root.appending(path: "2026年度")
        try FolderWriter.create(period, containing: [NewFolder("科研費A_10万円", stages)])
        #expect(try contents(of: root).contains("2026年度/科研費A_10万円/80_完了"))
    }

    @Test("同じ名前があれば、空のフォルダでも作らず、先客も変えない", arguments: [true, false])
    func taken(isEmpty: Bool) throws {
        try manager.createDirectory(
            at: isEmpty ? budget : budget.appending(path: "資料"), withIntermediateDirectories: true)
        let before = try contents(of: root)
        #expect(throws: FolderWriteError.nameTaken) { try FolderWriter.create(budget, containing: stages) }
        #expect(try contents(of: root) == before)
    }

    @Test("組み立ての途中で失敗したら、何も残さない")
    func failure() throws {
        let tooLong = stages + [NewFolder("90_" + String(repeating: "あ", count: 300))]
        #expect(throws: FolderWriteError.self) { try FolderWriter.create(budget, containing: tooLong) }
        #expect(try contents(of: root).isEmpty)
        #expect(throws: FolderWriteError.destinationMissing) {
            try FolderWriter.create(root.appending(path: "無い/科研費A"), containing: stages)
        }
        #expect(try contents(of: root).isEmpty)
    }

    @Test(
        "作ったときと違っていれば、ゴミ箱へ移さない",
        arguments: ["資料.pdf", ".隠れた書類", "10_検討中/電球_500円", "80_完了/請求書.pdf"])
    func added(path: String) throws {
        try FolderWriter.create(budget, containing: stages)
        try Data("中身".utf8).write(to: budget.appending(path: path))
        let before = try contents(of: root)
        #expect(throws: FolderWriteError.notEmpty) { try discard(stages) }
        #expect(try contents(of: root) == before)
        #expect(try contents(of: bin).isEmpty)
    }

    @Test("段階が消えたか、改名されたか、ファイルに替わっていても移さない")
    func changed() throws {
        try FolderWriter.create(budget, containing: stages)
        let stage = budget.appending(path: "80_完了")
        try manager.removeItem(at: stage)
        #expect(throws: FolderWriteError.notEmpty) { try discard(stages) }
        try Data("中身".utf8).write(to: stage)
        #expect(throws: FolderWriteError.notEmpty) { try discard(stages) }
        try manager.moveItem(at: stage, to: budget.appending(path: "81_完了"))
        #expect(throws: FolderWriteError.notEmpty) { try discard(stages) }
        #expect(try contents(of: bin).isEmpty)
    }

    @Test("もう無ければ、そう知らせる。ゴミ箱へ移せなければ残す")
    func refused() throws {
        #expect(throws: FolderWriteError.sourceMissing) { try discard(stages) }
        try FolderWriter.create(budget, containing: stages)
        #expect(throws: FolderWriteError.notPermitted) {
            try FolderWriter.discard(budget, containing: stages) { _ in throw POSIXError(.EPERM) }
        }
        #expect(try contents(of: root).count == 4)
    }

    @Test("メモも一緒に置く。書き換えられていれば、ゴミ箱へ移さない")
    func memo() throws {
        let memo = Data("終了: 2027-01-31\n".utf8)
        let file = budget.appending(path: "メモ.txt")
        try FolderWriter.create(budget, containing: stages, memo: memo)
        #expect(try Data(contentsOf: file) == memo)
        // メモを入れずに作ったとみなせば、余分なファイルになる
        #expect(throws: FolderWriteError.notEmpty) { try discard(stages) }
        try Data("終了: 2027-02-28\n".utf8).write(to: file)
        #expect(throws: FolderWriteError.notEmpty) {
            try FolderWriter.discard(budget, containing: stages, memo: memo, trash: trash)
        }
        try memo.write(to: file)
        try FolderWriter.discard(budget, containing: stages, memo: memo, trash: trash)
        #expect(try contents(of: root).isEmpty)

        let period = root.appending(path: "2026年度")
        try FolderWriter.create(period, containing: [NewFolder("科研費A_10万円", stages, memo: memo)])
        #expect(try Data(contentsOf: period.appending(path: "科研費A_10万円/メモ.txt")) == memo)
        #expect(try !contents(of: root).contains("2026年度/メモ.txt"))
    }
}
