import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 本物のフォルダを一時的に作って、メモを読み書きする
@Suite final class MemoFilesTests {
    private let root: URL
    private let folder: URL
    private let memo: URL
    private let manager = FileManager.default

    init() throws {
        root = manager.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        folder = root.appending(path: "10_検討中/電球_500円", directoryHint: .isDirectory)
        memo = folder.appending(path: "メモ.txt")
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// 案件の中にあるものすべて
    private func names(in folder: URL? = nil) throws -> [String] {
        try manager.contentsOfDirectory(atPath: (folder ?? self.folder).path).sorted()
    }

    private func fileNumber() throws -> Int? {
        try manager.attributesOfItem(atPath: memo.path)[.systemFileNumber] as? Int
    }

    // MARK: 読む

    @Test("メモが無いことと、空のメモを区別する")
    func missing() throws {
        #expect(try FolderScanner.memo(in: folder) == .missing)
        try Data().write(to: memo)
        #expect(try FolderScanner.memo(in: folder) == .text(""))
    }

    @Test("検索のために読むときも、メモが無いことと、読めないことを区別する", arguments: [true, false])
    func forSearch(fetching: Bool) throws {
        #expect(try FolderScanner.memo(in: folder, fetching: fetching) == .missing)
        try Data("購入先: Acme".utf8).write(to: memo)
        #expect(try FolderScanner.memo(in: folder, fetching: fetching) == .text("購入先: Acme"))
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: memo.path)
        #expect(throws: (any Error).self) { try FolderScanner.memo(in: folder, fetching: fetching) }
        #expect(throws: (any Error).self) {
            try FolderScanner.memo(in: root.appending(path: "無いフォルダ/中"), fetching: fetching)
        }
    }

    @Test("UTF-8 で読めなければ、推測した文を添えて、書き換えられないことを伝える", arguments: [String.Encoding.shiftJIS, .utf16])
    func unsupported(encoding: String.Encoding) throws {
        try #require("購入先: 株式会社アクメ。宛名を確認中です".data(using: encoding)).write(to: memo)
        #expect(try FolderScanner.memo(in: folder) == .unsupported(guess: "購入先: 株式会社アクメ。宛名を確認中です"))
    }

    @Test("リンクやフォルダは、置き換えると別のものになるので書き換えない")
    func notRegular() throws {
        let other = root.appending(path: "別のメモ.txt")
        try Data("文".utf8).write(to: other)
        try manager.createSymbolicLink(at: memo, withDestinationURL: other)
        #expect(try FolderScanner.memo(in: folder) == .unsupported(guess: nil))
        #expect(throws: MemoWriteError.changed(.unsupported(guess: nil))) {
            try FolderWriter.saveMemo("新しい文", in: folder, replacing: "文")
        }
        #expect(try Data(contentsOf: other) == Data("文".utf8))
    }

    // MARK: 保存する

    @Test("保存すると中身だけが変わり、余計なファイルを残さない")
    func save() throws {
        try FolderWriter.saveMemo("種別: a\r\n", in: folder, replacing: nil)
        #expect(try Data(contentsOf: memo) == Data("種別: a\r\n".utf8))
        let created = try manager.attributesOfItem(atPath: memo.path)[.creationDate] as? Date
        try FolderWriter.saveMemo("", in: folder, replacing: "種別: a\r\n")
        #expect(try Data(contentsOf: memo) == Data())
        #expect(try manager.attributesOfItem(atPath: memo.path)[.creationDate] as? Date == created)
        #expect(try names() == ["メモ.txt"])
    }

    @Test(
        "直し始めたときと中身が違えば、何も変えない",
        arguments: [("ほかの文", "前"), ("か\u{3099}", "が"), ("後からできた", nil), (nil, "前")] as [(String?, String?)])
    func changed(current: String?, expected: String?) throws {
        if let current { try Data(current.utf8).write(to: memo) }
        #expect(throws: MemoWriteError.changed(current.map { .text($0) } ?? .missing)) {
            try FolderWriter.saveMemo("自分の文", in: folder, replacing: expected)
        }
        #expect(try names() == (current == nil ? [] : ["メモ.txt"]))
        if let current { #expect(try Data(contentsOf: memo) == Data(current.utf8)) }
    }

    @Test("案件のフォルダが無ければ、作らずに失敗する")
    func folderMissing() throws {
        let gone = root.appending(path: "10_検討中/無い", directoryHint: .isDirectory)
        for expected in [nil, "前"] {
            #expect(throws: MemoWriteError.failed(.sourceMissing)) {
                try FolderWriter.saveMemo("文", in: gone, replacing: expected)
            }
        }
        #expect(!manager.fileExists(atPath: gone.path))
    }

    @Test("権限が無ければ、元のまま残す", arguments: [nil, "前"])
    func notPermitted(current: String?) throws {
        if let current { try Data(current.utf8).write(to: memo) }
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path) }
        #expect(throws: MemoWriteError.failed(.notPermitted)) {
            try FolderWriter.saveMemo("文", in: folder, replacing: current)
        }
        #expect(try names() == (current == nil ? [] : ["メモ.txt"]))
        if let current { #expect(try Data(contentsOf: memo) == Data(current.utf8)) }
    }

    // MARK: ひな形

    @Test("ひな形は書かれたままの中身を返す。無いか、空なら入れない")
    func template() throws {
        #expect(try FolderScanner.memoTemplate(in: root) == nil)
        let file = root.appending(path: "メモのひな形.txt")
        try Data().write(to: file)
        #expect(try FolderScanner.memoTemplate(in: root) == nil)
        try Data([0x82, 0xA0]).write(to: file)
        #expect(try FolderScanner.memoTemplate(in: root) == Data([0x82, 0xA0]))
    }

    private static let filled = Data("購入先: \n".utf8)

    /// 書類を入れずに作った案件を取り除く。ゴミ箱の代わりに消す
    private func discard(_ folder: URL, memo: Data?) throws {
        try FolderWriter.discard(folder, memo: memo, documents: []) {
            try FileManager.default.removeItem(at: $0)
        }
    }

    @Test("何も入れずに作ったフォルダは、空か .DS_Store だけなら取り除ける。もう無ければ知らせる")
    func discardEmpty() throws {
        try Data("Finder".utf8).write(to: folder.appending(path: ".DS_Store"))
        try discard(folder, memo: nil)
        #expect(try names(in: root.appending(path: "10_検討中")) == [])
        #expect(throws: FolderWriteError.sourceMissing) { try discard(folder, memo: nil) }
    }

    @Test("ひな形入りのフォルダを作り、元のままなら取り除ける")
    func createWithMemo() throws {
        let new = root.appending(path: "10_検討中/机", directoryHint: .isDirectory)
        try FolderWriter.create(new, memo: Self.filled)
        #expect(try names(in: new) == ["メモ.txt"])
        #expect(try Data(contentsOf: new.appending(path: "メモ.txt")) == Self.filled)
        try discard(new, memo: Self.filled)
        #expect(try names(in: root.appending(path: "10_検討中")) == ["電球_500円"])
    }

    @Test("ひな形入りでも、同じ名前や段階の無い場所には作らない")
    func createWithMemoRefused() throws {
        #expect(throws: FolderWriteError.nameTaken) {
            try FolderWriter.create(folder, memo: Self.filled)
        }
        #expect(try names() == [])
        #expect(throws: FolderWriteError.destinationMissing) {
            try FolderWriter.create(root.appending(path: "20_発注済/机"), memo: Self.filled)
        }
        #expect(try names(in: root) == ["10_検討中"])
    }

    @Test("メモが書き換えられているか、ほかに何かあれば、何も動かさない", arguments: ["メモ.txt", "請求書.pdf"])
    func keepsChanged(file: String) throws {
        try Self.filled.write(to: memo)
        try Data("後から".utf8).write(to: folder.appending(path: file))
        let before = try names()
        let number = try fileNumber()
        #expect(throws: FolderWriteError.notEmpty) {
            try discard(folder, memo: Self.filled)
        }
        #expect(try names() == before)
        // 一度消して書き直すと、Google Drive では別のファイルになる
        #expect(try fileNumber() == number)
        #expect(try Data(contentsOf: folder.appending(path: file)) == Data("後から".utf8))
    }

    @Test("ひな形を入れずに作ったなら、後から書いたメモを消さない")
    func keepsWrittenMemo() throws {
        try Data("文".utf8).write(to: memo)
        #expect(throws: FolderWriteError.notEmpty) { try discard(folder, memo: nil) }
        #expect(try names() == ["メモ.txt"])
    }
}
