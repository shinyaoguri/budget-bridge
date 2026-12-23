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
    private let stages: [NewItem] = [.folder("10_検討中"), .folder("20_伺い/承認"), .folder("80_完了")]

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

    private func discard(_ children: [NewItem]) throws {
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
        try FolderWriter.create(period, containing: [.folder("科研費A_10万円", stages)])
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
        let tooLong = stages + [.folder("90_" + String(repeating: "あ", count: 300))]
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

    private var withRules: [NewItem] { stages + [.file("残額の計算.txt", Data("見積中: 引く\n".utf8))] }

    @Test("ファイルも一緒に作り、そのままならゴミ箱へ移せる")
    func file() throws {
        try FolderWriter.create(budget, containing: withRules)
        let file = budget.appending(path: "残額の計算.txt")
        #expect(try String(contentsOf: file, encoding: .utf8) == "見積中: 引く\n")
        try discard(withRules)
        #expect(try contents(of: root).isEmpty)
        #expect(try contents(of: bin).contains("科研費A_10万円/残額の計算.txt"))
    }

    @Test("ファイルを書けなければ、フォルダも残さない")
    func fileFailure() throws {
        let tooLong = stages + [.file(String(repeating: "あ", count: 300), Data())]
        #expect(throws: FolderWriteError.self) { try FolderWriter.create(budget, containing: tooLong) }
        #expect(try contents(of: root).isEmpty)
    }

    @Test("ファイルが書き換えられたか、消えたか、フォルダやリンクに替わっていれば移さない")
    func fileChanged() throws {
        try FolderWriter.create(budget, containing: withRules)
        let file = budget.appending(path: "残額の計算.txt")
        try Data("見積中: 引か\n".utf8).write(to: file)
        #expect(throws: FolderWriteError.notEmpty) { try discard(withRules) }
        try manager.removeItem(at: file)
        #expect(throws: FolderWriteError.notEmpty) { try discard(withRules) }
        try manager.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(throws: FolderWriteError.notEmpty) { try discard(withRules) }
        try manager.removeItem(at: file)
        let original = base.appending(path: "元.txt")
        try Data("見積中: 引く\n".utf8).write(to: original)
        try manager.createSymbolicLink(at: file, withDestinationURL: original)
        #expect(throws: FolderWriteError.notEmpty) { try discard(withRules) }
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
}
