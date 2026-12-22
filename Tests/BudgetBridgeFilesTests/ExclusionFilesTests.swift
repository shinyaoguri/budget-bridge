import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 本物のフォルダを一時的に作って、対象外の一覧を読み書きする
@Suite final class ExclusionFilesTests {
    private let root: URL
    private let file: URL
    private static let photos = FolderPath(["写真"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        file = root.appending(path: "はじめにお読みください.txt")
        try FileManager.default.createDirectory(
            at: root.appending(path: "写真/春"), withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func exclusions() throws -> [FolderPath]? {
        try FolderScanner.scan(root, fetching: true).exclusions
    }

    @Test("無ければ作り、外すと一覧だけから消える。フォルダには触れない")
    func addAndRemove() throws {
        #expect(try exclusions() == [])
        try FolderWriter.setExcluded(true, Self.photos, in: root)
        #expect(try exclusions() == [Self.photos])
        try FolderWriter.setExcluded(false, Self.photos, in: root)
        #expect(try exclusions() == [])
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: root.path).sorted() == [
                "はじめにお読みください.txt", "写真",
            ])
        #expect(FileManager.default.fileExists(atPath: root.appending(path: "写真/春").path))
    }

    @Test("無い一覧から外そうとしても、ファイルを作らない")
    func removeFromMissing() throws {
        try FolderWriter.setExcluded(false, Self.photos, in: root)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("直前にほかで書かれた行も残す")
    func keepsOthers() throws {
        try Data("手順\r\n\r\n管理の対象にしないフォルダ\r\n古い\r\n".utf8).write(to: file)
        try FolderWriter.setExcluded(true, Self.photos, in: root)
        #expect(try Data(contentsOf: file) == Data("手順\r\n\r\n管理の対象にしないフォルダ\r\n古い\r\n写真\r\n".utf8))
    }

    @Test("UTF-8 で読めなければ、対象外が無いとはみなさず、書き換えもしない")
    func unsupported() throws {
        let data = try #require("管理の対象にしないフォルダ\n写真\n".data(using: .shiftJIS))
        try data.write(to: file)
        #expect(try exclusions() == nil)
        #expect(throws: FolderWriteError.self) {
            try FolderWriter.setExcluded(true, Self.photos, in: self.root)
        }
        #expect(try Data(contentsOf: file) == data)
    }

    @Test("読む権限が無ければ、対象外が無いとはみなさない")
    func notPermitted() throws {
        try Data("管理の対象にしないフォルダ\n写真\n".utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        #expect(try exclusions() == nil)
    }

    @Test("一覧に書けない名前なら、何も変えない")
    func unwritableName() throws {
        #expect(throws: FolderWriteError.self) {
            try FolderWriter.setExcluded(true, FolderPath(["a > b"]), in: self.root)
        }
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }
}
