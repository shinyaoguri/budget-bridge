import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 一時的に作った本物のフォルダで、ルートの案内と形式の番号を読み書きする
@Suite final class GuideFileTests {
    private let root: URL
    private let manager = FileManager.default
    private var file: URL { root.appending(path: "はじめにお読みください.txt") }

    init() throws {
        root = manager.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func format() throws -> LedgerFormat {
        try FolderScanner.scan(root, fetching: false).ledger.format
    }

    private func discard(_ guide: RootGuide = .people) throws {
        try FolderWriter.discardGuide(guide, from: root) { try FileManager.default.removeItem(at: $0) }
    }

    @Test("無ければ置き、置いたままなら取り除ける")
    func addAndDiscard() throws {
        #expect(try format() == .supported)
        #expect(try FolderWriter.addGuide(.people, to: root))
        #expect(try String(contentsOf: file, encoding: .utf8).hasPrefix("形式: 1\n"))
        #expect(try format() == .supported)
        try discard()
        #expect(try manager.contentsOfDirectory(atPath: root.path).isEmpty)
    }

    @Test("すでにあれば書き換えず、置いた後に書き換えられていれば取り除かない")
    func keepsOthers() throws {
        let data = Data("研究室の決まり\n".utf8)
        try data.write(to: file)
        #expect(try !FolderWriter.addGuide(.people, to: root))
        try discard()
        #expect(try Data(contentsOf: file) == data)
    }

    @Test("AI 向けの案内も、無いときだけ置き、書き換えられていれば取り除かない")
    func agents() throws {
        let agents = root.appending(path: "AGENTS.md")
        #expect(try FolderWriter.addGuide(.agents, to: root))
        #expect(try String(contentsOf: agents, encoding: .utf8) == RootGuide.agents.text)
        #expect(!manager.fileExists(atPath: file.path))
        try discard(.agents)
        #expect(!manager.fileExists(atPath: agents.path))

        let data = Data("# 研究室の決まり\n".utf8)
        try data.write(to: agents)
        #expect(try !FolderWriter.addGuide(.agents, to: root))
        try discard(.agents)
        #expect(try Data(contentsOf: agents) == data)
    }

    @Test("新しい番号と、読み取れないものを見分ける")
    func formats() throws {
        try Data("形式: 2\n".utf8).write(to: file)
        #expect(try format() == .newer(2))
        try #require("形式: 2\n".data(using: .shiftJIS)).write(to: file)
        #expect(try format() == .unreadable)
        try manager.removeItem(at: file)
        try manager.createDirectory(at: file, withIntermediateDirectories: false)
        #expect(try format() == .unreadable)
    }

    @Test("中を読めなければ、無いのとは区別する")
    func unread() throws {
        try Data("形式: 2\n".utf8).write(to: file)
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        #expect(try format() == .unread)
    }
}
