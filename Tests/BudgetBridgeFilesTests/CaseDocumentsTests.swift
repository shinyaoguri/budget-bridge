import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 本物のフォルダを一時的に作り、すでにある案件への書類の追加と取り消しを試す
@Suite final class CaseDocumentsTests {
    private let base: URL
    private let folder: URL
    private let inbox: URL
    private let bin: URL
    private let manager = FileManager.default

    init() throws {
        base = manager.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        folder = base.appending(path: "10_検討中/電球_500円", directoryHint: .isDirectory)
        inbox = base.appending(path: "受け取り", directoryHint: .isDirectory)
        bin = base.appending(path: "ゴミ箱", directoryHint: .isDirectory)
        for folder in [folder, inbox, bin] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func document(_ name: String, _ text: String = "中身") throws -> SourceDocument {
        let url = inbox.appending(path: name)
        try Data(text.utf8).write(to: url)
        return try SourceDocument.read(url).document
    }

    private func put(_ name: String, _ text: String) throws {
        try Data(text.utf8).write(to: folder.appending(path: name))
    }

    /// 案件の中の、名前と中身
    private func contents() throws -> [String: String] {
        var found: [String: String] = [:]
        for name in try manager.contentsOfDirectory(atPath: folder.path) {
            let data = try Data(contentsOf: folder.appending(path: name))
            found[name.precomposedStringWithCanonicalMapping] = String(decoding: data, as: UTF8.self)
        }
        return found
    }

    private func trash(_ url: URL) throws {
        try manager.moveItem(
            at: url, to: bin.appending(path: "\(UUID().uuidString) \(url.lastPathComponent)"))
    }

    /// ゴミ箱の中のものの、元の名前
    private func trashed() throws -> [String] {
        try manager.contentsOfDirectory(atPath: bin.path).map { String($0.dropFirst(37)) }.sorted()
    }

    @discardableResult
    private func add(_ document: SourceDocument, to folder: URL) throws -> SourceDocument {
        try FolderWriter.add(document, to: folder, trash: trash)
    }

    private func discard(_ document: SourceDocument) throws {
        try FolderWriter.discard(document, from: folder, trash: trash)
    }

    // MARK: 足す

    @Test("書類を足して元をゴミ箱へ片付け、すでにあるものは変えない")
    func add() throws {
        try put("見積書.pdf", "見積")
        let added = try add(try document("請求書.pdf"), to: folder)
        #expect(added.name.precomposedStringWithCanonicalMapping == "請求書.pdf")
        #expect(try contents() == ["見積書.pdf": "見積", "請求書.pdf": "中身"])
        #expect(added.isMoved)
        #expect(try manager.contentsOfDirectory(atPath: inbox.path).isEmpty)
        #expect(try trashed().map(\.precomposedStringWithCanonicalMapping) == ["請求書.pdf"])
        #expect(try manager.contentsOfDirectory(atPath: folder.deletingLastPathComponent().path).count == 1)
    }

    @Test("名前だけが同じなら、空いている番号を付ける")
    func sameName() throws {
        try put("A.pdf", "一")
        try put("a 2.pdf", "二")
        #expect(try add(try document("a.pdf", "三つ目"), to: folder).name == "a 3.pdf")
        #expect(try contents() == ["A.pdf": "一", "a 2.pdf": "二", "a 3.pdf": "三つ目"])
    }

    @Test("こちらの調べでは空いていても、ディスクが同じ名前とみなすなら、上書きせずに次の番号にする")
    func sameNameOnlyOnDisk() throws {
        // ギリシャ文字の語末の形。小文字にそろえただけでは、大文字と同じにならない
        try put("ς.pdf", "一")
        let added = try add(try document("Σ.pdf", "二つ目"), to: folder)
        #expect(added.name == "Σ 2.pdf")
        #expect(try contents() == ["ς.pdf": "一", "Σ 2.pdf": "二つ目"])
    }

    @Test("メモとして読まれる名前では入れない")
    func memoName() throws {
        #expect(try add(try document("メモ.txt"), to: folder).name == "メモ 2.txt")
    }

    @Test("同じ中身がすでにあれば、名前が違っても足さない")
    func sameContents() throws {
        try put("請求書.pdf", "中身")
        #expect(throws: FolderWriteError.alreadyInside(name: "0001.pdf", existing: "請求書.pdf")) {
            try add(try document("0001.pdf"), to: folder)
        }
        #expect(try contents() == ["請求書.pdf": "中身"])
        #expect(try manager.contentsOfDirectory(atPath: inbox.path) == ["0001.pdf"])
    }

    @Test("すでに案件の中にある書類を落としても、消えない")
    func alreadyInside() throws {
        try put("a.pdf", "中身")
        let own = try SourceDocument.read(folder.appending(path: "a.pdf")).document
        #expect(throws: FolderWriteError.alreadyInside(name: "a.pdf", existing: "a.pdf")) {
            try add(own, to: folder)
        }
        #expect(try contents() == ["a.pdf": "中身"])
        #expect(try trashed().isEmpty)
    }

    @Test("元を片付けられなければ、足したまま両方に残し、取り消しは足した分だけにする")
    func originalStays() throws {
        let document = try document("a.pdf")
        let added = try FolderWriter.add(document, to: folder) { _ in throw CocoaError(.featureUnsupported) }
        #expect(!added.isMoved)
        #expect(added.isLeftBehind)
        #expect(try contents() == ["a.pdf": "中身"])
        #expect(try Data(contentsOf: document.source) == Data("中身".utf8))

        try discard(added)
        #expect(try contents().isEmpty)
        #expect(try Data(contentsOf: document.source) == Data("中身".utf8))
    }

    @Test("リンクの先と、触れないように頼まれた書類は、足しても片付けない")
    func untouchedOriginal() throws {
        let target = try document("a.pdf", "一").source
        let link = inbox.appending(path: "リンク")
        try manager.createSymbolicLink(at: link, withDestinationURL: target)
        let kept = try document("b.pdf", "二").source
        for document in [
            try SourceDocument.read(link).document,
            try SourceDocument.read(kept, keepsOriginal: true).document,
        ] {
            let added = try add(document, to: folder)
            #expect(!added.isMoved)
            #expect(!added.isLeftBehind)
        }
        #expect(try contents() == ["a.pdf": "一", "b.pdf": "二"])
        #expect(try manager.contentsOfDirectory(atPath: inbox.path).count == 3)
        #expect(try trashed().isEmpty)
    }

    @Test("大きさだけが同じ書類は、別のものとして足す")
    func sameSize() throws {
        try put("a.pdf", "AB")
        #expect(try add(try document("b.pdf", "CD"), to: folder).name == "b.pdf")
    }

    @Test("大きさの違う書類は、比べるために読まない。同じ大きさで読めなければ、足さずに知らせる")
    func unreadableExisting() throws {
        try put("秘密.pdf", "とても長い中身")
        let secret = folder.appending(path: "秘密.pdf").path
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: secret)
        defer { try? manager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: secret) }
        #expect(try add(try document("a.pdf", "短い"), to: folder).name == "a.pdf")

        #expect(throws: FolderWriteError.document(name: "秘密.pdf", .notPermitted)) {
            try add(try document("b.pdf", "とても長い中味"), to: folder)
        }
        #expect(try manager.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @Test("確かめた後に元の書類が変わったか、無くなっていれば足さない")
    func sourceChanged() throws {
        let changed = try document("a.pdf")
        try Data("別の中身".utf8).write(to: changed.source)
        #expect(throws: FolderWriteError.document(name: "a.pdf", .changed)) {
            try add(changed, to: folder)
        }
        try manager.removeItem(at: changed.source)
        #expect(throws: FolderWriteError.document(name: "a.pdf", .missing)) {
            try add(changed, to: folder)
        }
        #expect(try contents().isEmpty)
    }

    @Test("案件のフォルダが無ければ作らない。書き込めなければ理由を出す")
    func noFolder() throws {
        let document = try document("a.pdf")
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        #expect(throws: FolderWriteError.notPermitted) { try add(document, to: folder) }
        try manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try manager.removeItem(at: folder)
        #expect(throws: FolderWriteError.sourceMissing) { try add(document, to: folder) }
        #expect(!manager.fileExists(atPath: folder.path))
    }

    // MARK: 取り消す

    @Test("足した書類だけを元の場所へ戻し、更新日時も引き継ぐ。もう一度足せる")
    func undo() throws {
        try put("a.pdf", "一")
        let document = try document("a.pdf")
        let modified = Date(timeIntervalSince1970: 1_700_000_000)
        try manager.setAttributes([.modificationDate: modified], ofItemAtPath: document.source.path)
        let added = try add(document, to: folder)
        #expect(added.name == "a 2.pdf")

        // ゴミ箱を空にした後でも戻せる
        for name in try manager.contentsOfDirectory(atPath: bin.path) {
            try manager.removeItem(at: bin.appending(path: name))
        }
        try discard(added)
        #expect(try contents() == ["a.pdf": "一"])
        #expect(try Data(contentsOf: document.source) == Data("中身".utf8))
        #expect(
            try manager.attributesOfItem(atPath: document.source.path)[.modificationDate] as? Date == modified
        )
        #expect(try trashed() == ["a 2.pdf"])
        #expect(try add(added, to: folder).isMoved)
    }

    @Test("元の場所がふさがっているか、無くなっていれば、何も変えずに知らせる")
    func undoWithoutPlace() throws {
        let added = try add(try document("a.pdf"), to: folder)
        try Data("別の書類".utf8).write(to: added.source)
        #expect(throws: FolderWriteError.originalPlaceTaken(name: "a.pdf")) { try discard(added) }
        #expect(try Data(contentsOf: added.source) == Data("別の書類".utf8))

        try manager.removeItem(at: inbox)
        #expect(throws: FolderWriteError.originalPlaceMissing(name: "a.pdf")) { try discard(added) }
        #expect(!manager.fileExists(atPath: inbox.path))
        #expect(try contents() == ["a.pdf": "中身"])
        #expect(try trashed() == ["a.pdf"])
    }

    @Test("案件の側を片付けられなければ、戻した分を片付けて、足したときのままにする")
    func undoHalfway() throws {
        let added = try add(try document("a.pdf"), to: folder)
        let inside = folder.appending(path: "a.pdf").resolvingSymlinksInPath()
        #expect(throws: FolderWriteError.self) {
            try FolderWriter.discard(added, from: folder) {
                if $0.resolvingSymlinksInPath() == inside { throw CocoaError(.featureUnsupported) }
                try trash($0)
            }
        }
        #expect(try contents() == ["a.pdf": "中身"])
        #expect(try manager.contentsOfDirectory(atPath: inbox.path).isEmpty)
    }

    @Test("足した後に中身が変わったか、別のものに置き換わっていれば、触らずに知らせる")
    func undoChanged() throws {
        let added = try add(try document("a.pdf"), to: folder)
        let binned = try trashed()
        try put("a.pdf", "書き込み")
        #expect(throws: FolderWriteError.document(name: "a.pdf", .changed)) { try discard(added) }
        #expect(try contents() == ["a.pdf": "書き込み"])

        let copy = folder.appending(path: "a.pdf")
        try manager.removeItem(at: copy)
        #expect(throws: FolderWriteError.sourceMissing) { try discard(added) }
        // 指している中身が同じでも、足した書類ではない
        let same = try document("同じ中身.pdf").source
        try manager.createSymbolicLink(at: copy, withDestinationURL: same)
        #expect(throws: FolderWriteError.document(name: "a.pdf", .changed)) { try discard(added) }
        #expect(!manager.fileExists(atPath: added.source.path))
        #expect(try trashed() == binned)
    }
}
