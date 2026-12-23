import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 本物のフォルダを一時的に作り、書類の写しを入れた案件の作成と取り消しを試す
@Suite final class SourceDocumentTests {
    private let base: URL
    private let stage: URL
    private let inbox: URL
    private let bin: URL
    private let manager = FileManager.default
    private static let memo = Data("支払方法: 振込\n".utf8)

    init() throws {
        base = manager.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        stage = base.appending(path: "10_検討中", directoryHint: .isDirectory)
        inbox = base.appending(path: "受け取り", directoryHint: .isDirectory)
        bin = base.appending(path: "ゴミ箱", directoryHint: .isDirectory)
        for folder in [stage, inbox, bin] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private var folder: URL { stage.appending(path: "電球_500円", directoryHint: .isDirectory) }

    private func write(_ name: String, _ text: String = "中身") throws -> URL {
        let url = inbox.appending(path: name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func document(_ name: String, _ text: String = "中身") throws -> SourceDocument {
        try SourceDocument.read(try write(name, text)).document
    }

    private func names(in folder: URL) throws -> Set<String> {
        Set(try manager.subpathsOfDirectory(atPath: folder.path).map(\.precomposedStringWithCanonicalMapping))
    }

    private func discard(_ documents: [SourceDocument], memo: Data? = memo) throws {
        let bin = bin
        try FolderWriter.discard(folder, memo: memo, documents: documents) {
            try FileManager.default.moveItem(at: $0, to: bin.appending(path: $0.lastPathComponent))
        }
    }

    // MARK: 読む

    @Test("読めない書類は、理由を区別する")
    func unreadable() throws {
        #expect(throws: DocumentProblem.isFolder) { try SourceDocument.read(inbox) }
        #expect(throws: DocumentProblem.missing) {
            try SourceDocument.read(inbox.appending(path: "無い.pdf"))
        }
        let locked = try write("秘密.pdf")
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        #expect(throws: DocumentProblem.notPermitted) { try SourceDocument.read(locked) }
    }

    @Test("リンクとエイリアスは、指している書類を読む")
    func links() throws {
        let target = try write("請求書.pdf", "本物")
        let link = inbox.appending(path: "リンク")
        try manager.createSymbolicLink(at: link, withDestinationURL: target)
        let alias = inbox.appending(path: "エイリアス")
        try URL.writeBookmarkData(
            target.bookmarkData(options: .suitableForBookmarkFile), to: alias)
        for url in [link, alias] {
            let found = try SourceDocument.read(url)
            #expect(found.data == Data("本物".utf8))
            #expect(found.document.name.precomposedStringWithCanonicalMapping == "請求書.pdf")
        }
    }

    // MARK: 作る

    @Test("書類の写しとメモを入れて作り、元の書類は変えない")
    func create() throws {
        let documents = [try document("請求書.pdf", "請求"), try document("領収書.pdf", "領収")]
        let source = documents[0].source
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        try manager.setAttributes([.modificationDate: modified], ofItemAtPath: source.path)
        let quarantine = Array("0083;00000000;Test;".utf8)
        setxattr(source.path, "com.apple.quarantine", quarantine, quarantine.count, 0, 0)

        try FolderWriter.create(folder, memo: Self.memo, documents: documents)
        #expect(try names(in: folder) == ["請求書.pdf", "領収書.pdf", "メモ.txt"])
        let copy = folder.appending(path: "請求書.pdf")
        #expect(try Data(contentsOf: copy) == Data("請求".utf8))
        #expect(try manager.attributesOfItem(atPath: copy.path)[.modificationDate] as? Date == modified)
        #expect(getxattr(copy.path, "com.apple.quarantine", nil, 0, 0, 0) > 0)
        #expect(try names(in: inbox) == ["請求書.pdf", "領収書.pdf"])
        #expect(try Data(contentsOf: source) == Data("請求".utf8))
    }

    @Test("1 つでも写せなければ、何も残さない")
    func failure() throws {
        let kept = try document("請求書.pdf")
        let changed = try document("領収書.pdf", "確かめたとき")
        _ = try write("領収書.pdf", "書き換えた後")
        #expect(throws: FolderWriteError.document(name: changed.name, .changed)) {
            try FolderWriter.create(folder, documents: [kept, changed])
        }
        try manager.removeItem(at: changed.source)
        #expect(throws: FolderWriteError.document(name: changed.name, .missing)) {
            try FolderWriter.create(folder, documents: [kept, changed])
        }
        #expect(try names(in: stage).isEmpty)
    }

    @Test("名前が重なっていたら、片方を失う代わりに失敗する")
    func sameName() throws {
        let one = try document("請求書.pdf", "一")
        var other = try document("別.pdf", "二")
        other.name = one.name
        #expect(throws: FolderWriteError.self) {
            try FolderWriter.create(folder, documents: [one, other])
        }
        #expect(try names(in: stage).isEmpty)
    }

    @Test("同じ名前の案件があれば、先客も元の書類も変えない")
    func taken() throws {
        try manager.createDirectory(at: folder, withIntermediateDirectories: false)
        let document = try document("請求書.pdf")
        #expect(throws: FolderWriteError.nameTaken) {
            try FolderWriter.create(folder, documents: [document])
        }
        #expect(try names(in: stage) == ["電球_500円"])
        #expect(try names(in: inbox) == ["請求書.pdf"])
    }

    // MARK: 取り消す

    @Test("作ったときのままなら、フォルダごとゴミ箱へ移す")
    func discardUntouched() throws {
        let documents = [try document("請求書.pdf")]
        try FolderWriter.create(folder, memo: Self.memo, documents: documents)
        try Data().write(to: folder.appending(path: ".DS_Store"))
        try discard(documents)
        #expect(try names(in: stage).isEmpty)
        #expect(try names(in: bin).isSuperset(of: ["電球_500円/請求書.pdf", "電球_500円/メモ.txt"]))
        #expect(try names(in: inbox) == ["請求書.pdf"])
    }

    @Test(
        "何かが加わったか、変わったか、消えたら、移さない",
        arguments: ["足す", "書類を変える", "メモを変える", "消す", "改名する", "フォルダに替える"])
    func discardTouched(change: String) throws {
        let documents = [try document("請求書.pdf")]
        try FolderWriter.create(folder, memo: Self.memo, documents: documents)
        let copy = folder.appending(path: "請求書.pdf")
        switch change {
        case "足す": try Data().write(to: folder.appending(path: "領収書.pdf"))
        case "書類を変える": try Data("書き込み".utf8).write(to: copy)
        case "メモを変える": try Data("別".utf8).write(to: folder.appending(path: "メモ.txt"))
        case "消す": try manager.removeItem(at: copy)
        case "改名する": try manager.moveItem(at: copy, to: folder.appending(path: "別.pdf"))
        default:
            try manager.removeItem(at: copy)
            try manager.createDirectory(at: copy, withIntermediateDirectories: false)
        }
        let before = try names(in: stage)
        #expect(throws: FolderWriteError.notEmpty) { try discard(documents) }
        #expect(try names(in: stage) == before)
        #expect(try names(in: bin).isEmpty)
    }
}
