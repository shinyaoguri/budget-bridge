import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 本物のフォルダを一時的に作って変更する
@Suite final class FolderWriterTests {
    private let root: URL
    private let manager = FileManager.default

    init() throws {
        root = manager.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for stage in ["10_検討中", "20_発注済"] {
            try manager.createDirectory(
                at: root.appending(path: stage), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func item(_ path: String, text: String = "書類") throws -> URL {
        let url = root.appending(path: path, directoryHint: .isDirectory)
        try manager.createDirectory(at: url, withIntermediateDirectories: false)
        try Data(text.utf8).write(to: url.appending(path: "請求書.txt"))
        return url
    }

    /// 中にあるものすべての、位置と中身
    private func snapshot() throws -> [String: Data?] {
        var found: [String: Data?] = [:]
        for path in try manager.subpathsOfDirectory(atPath: root.path) {
            found[path] = manager.contents(atPath: root.appending(path: path).path)
        }
        return found
    }

    @Test("中の書類ごと移し、元には何も残さない", arguments: ["電球_500円", "A4:B5 用紙_500円", "Café が_500円"])
    func move(name: String) throws {
        let source = try item("10_検討中/\(name)")
        try FolderWriter.move(source, to: root.appending(path: "20_発注済/\(name)"))
        #expect(
            try snapshot() == [
                "10_検討中": nil, "20_発注済": nil, "20_発注済/\(name)": nil,
                "20_発注済/\(name)/請求書.txt": Data("書類".utf8),
            ])
    }

    @Test("移動先に同じ名前があれば、どちらも変えない", arguments: [true, false])
    func nameTaken(isEmpty: Bool) throws {
        let source = try item("10_検討中/電球_500円")
        let taken = root.appending(path: "20_発注済/電球_500円")
        if isEmpty {
            try manager.createDirectory(at: taken, withIntermediateDirectories: false)
        } else {
            _ = try item("20_発注済/電球_500円", text: "先客")
        }
        let before = try snapshot()
        #expect(throws: FolderWriteError.nameTaken) { try FolderWriter.move(source, to: taken) }
        #expect(try snapshot() == before)
    }

    @Test("元と移動先の、どちらが無いのかを区別する")
    func missing() throws {
        let source = try item("10_検討中/電球_500円")
        #expect(throws: FolderWriteError.destinationMissing) {
            try FolderWriter.move(source, to: root.appending(path: "30_受取済/電球_500円"))
        }
        #expect(throws: FolderWriteError.sourceMissing) {
            try FolderWriter.move(
                root.appending(path: "10_検討中/無い"), to: root.appending(path: "20_発注済/無い"))
        }
        #expect(try snapshot().count == 4)
    }

    @Test("権限が無ければ、何も変えない")
    func notPermitted() throws {
        let source = try item("10_検討中/電球_500円")
        let stage = root.appending(path: "20_発注済")
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: stage.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stage.path) }
        #expect(throws: FolderWriteError.notPermitted) {
            try FolderWriter.move(source, to: stage.appending(path: "電球_500円"))
        }
        #expect(manager.fileExists(atPath: source.path))
    }

    @Test("大文字と小文字だけの違いでも改名できる")
    func caseOnly() throws {
        let source = try item("10_検討中/acme 電球_500円")
        try FolderWriter.move(source, to: root.appending(path: "10_検討中/Acme 電球_500円"))
        #expect(
            try manager.contentsOfDirectory(atPath: root.appending(path: "10_検討中").path)
                == ["Acme 電球_500円"])
    }

    @Test("画面に出る名前から、ディスク上の場所を決める")
    func renamed() throws {
        let source = try item("10_検討中/電球_500円")
        let destination = FolderWriter.renamed(source, to: "A4/B5 用紙_500円")
        try FolderWriter.move(source, to: destination)
        #expect(
            try manager.contentsOfDirectory(atPath: root.appending(path: "10_検討中").path)
                == ["A4:B5 用紙_500円"])
    }

    @Test("長すぎる名前は、何も変えずに断る")
    func nameTooLong() throws {
        let source = try item("10_検討中/電球_500円")
        let before = try snapshot()
        #expect(throws: FolderWriteError.nameTooLong) {
            try FolderWriter.move(
                source, to: FolderWriter.renamed(source, to: String(repeating: "あ", count: 300)))
        }
        #expect(try snapshot() == before)
    }

    @Test("空のフォルダを作る。画面に出る `/` は、ディスク上では `:` にする")
    func create() throws {
        let stage = root.appending(path: "10_検討中")
        try FolderWriter.create(FolderWriter.child(of: stage, named: "A4/B5 用紙_500円"))
        #expect(
            try snapshot() == ["10_検討中": nil, "20_発注済": nil, "10_検討中/A4:B5 用紙_500円": nil])
    }

    @Test("同じ名前があれば作らず、先客も変えない")
    func createTaken() throws {
        let taken = try item("10_検討中/電球_500円")
        let before = try snapshot()
        #expect(throws: FolderWriteError.nameTaken) { try FolderWriter.create(taken) }
        #expect(try snapshot() == before)
    }

    @Test("段階のフォルダが無ければ、補わずに失敗する")
    func createWithoutStage() throws {
        let before = try snapshot()
        #expect(throws: FolderWriteError.destinationMissing) {
            try FolderWriter.create(root.appending(path: "30_受取済/電球"))
        }
        #expect(try snapshot() == before)
    }

    @Test("長すぎる名前と、権限の無い場所には作らない")
    func createRefused() throws {
        let stage = root.appending(path: "10_検討中")
        #expect(throws: FolderWriteError.nameTooLong) {
            try FolderWriter.create(
                FolderWriter.child(of: stage, named: String(repeating: "あ", count: 300)))
        }
        try manager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: stage.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stage.path) }
        #expect(throws: FolderWriteError.notPermitted) {
            try FolderWriter.create(stage.appending(path: "電球"))
        }
        #expect(try snapshot() == ["10_検討中": nil, "20_発注済": nil])
    }

    @Test("空のフォルダだけを取り除く。見えないファイルが 1 つあっても残す", arguments: ["請求書.pdf", ".DS_Store"])
    func removeEmpty(file: String) throws {
        let folder = root.appending(path: "10_検討中/電球")
        try FolderWriter.create(folder)
        try Data("中身".utf8).write(to: folder.appending(path: file))
        let before = try snapshot()
        #expect(throws: FolderWriteError.notEmpty) { try FolderWriter.removeEmpty(folder) }
        #expect(try snapshot() == before)

        try manager.removeItem(at: folder.appending(path: file))
        try FolderWriter.removeEmpty(folder)
        #expect(try snapshot() == ["10_検討中": nil, "20_発注済": nil])
        #expect(throws: FolderWriteError.sourceMissing) { try FolderWriter.removeEmpty(folder) }
    }

    @Test("種類の分からない失敗には、報告に使う番号を付ける")
    func codes() {
        let source = URL(filePath: "/tmp/無い")
        #expect(FolderWriter.error(for: ENOSPC, source: source).codes == "NSPOSIXErrorDomain 28")
        let full = CocoaError(.fileWriteOutOfSpace)
        #expect(FolderWriter.reason(for: full).codes == "NSCocoaErrorDomain 640")
        #expect(FolderWriter.error(for: EACCES, source: source) == .notPermitted)
    }
}

extension FolderWriteError {
    fileprivate var codes: String? {
        if case .other(_, let codes) = self { codes?.text } else { nil }
    }
}
