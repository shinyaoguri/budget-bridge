import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 本物のフォルダを一時的に作って、残額から引く段階を読み書きする
@Suite final class BalanceRulesFilesTests {
    private let root: URL
    private let budget: URL
    private var file: URL { budget.appending(path: "残額の計算.txt") }
    private static let path = FolderPath(["科研費A_10万円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        budget = root.appending(path: "科研費A_10万円")
        for path in ["10_検討中", "20_発注済/電球_500円", "80_完了"] {
            try FileManager.default.createDirectory(
                at: budget.appending(path: path), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func scan() throws -> FolderScan { try FolderScanner.scan(root, fetching: true) }

    @Test("無ければ作り、引くことに戻すと行だけが消える")
    func setAndReset() throws {
        #expect(try scan().rules.isEmpty)
        try FolderWriter.setRule(false, for: "発注済", in: budget)
        #expect(try scan().rules[Self.path]?["発注済"] == false)
        try FolderWriter.setRule(nil, for: "発注済", in: budget)
        #expect(try scan().rules[Self.path]?["発注済"] == .some(nil))
        #expect(FileManager.default.fileExists(atPath: file.path))
        #expect(FileManager.default.fileExists(atPath: budget.appending(path: "20_発注済/電球_500円").path))
    }

    @Test("無い行を消しても、ファイルを作らない")
    func resetMissing() throws {
        try FolderWriter.setRule(nil, for: "発注済", in: budget)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test("直前にほかで書かれた行も残す")
    func keepsOthers() throws {
        try Data("検討中: 引く\r\n\r\n年度末に見直す".utf8).write(to: file)
        try FolderWriter.setRule(false, for: "発注済", in: budget)
        #expect(try Data(contentsOf: file) == Data("検討中: 引く\r\n発注済: 引かない\r\n\r\n年度末に見直す".utf8))
    }

    @Test("予算の金額が変わってフォルダ名が変わっても、設定が付いていく")
    func renamedBudget() throws {
        try FolderWriter.setRule(false, for: "発注済", in: budget)
        try FileManager.default.moveItem(at: budget, to: root.appending(path: "科研費A_12万円"))
        let scan = try scan()
        let ledger = Ledger.read(root: scan.root, rules: scan.rules, unreadRules: scan.unreadRules)
        let balance = try #require(ledger.balance(of: ledger.budgets[0]))
        #expect(balance.remaining == 120_000)
        #expect(balance.notDeducted == 500)
    }

    @Test("UTF-8 で読めなければ、決めていないとはみなさず、書き換えもしない")
    func unsupported() throws {
        let data = try #require("発注済: 引かない\n".data(using: .shiftJIS))
        try data.write(to: file)
        let scan = try scan()
        #expect(scan.rules.isEmpty)
        #expect(scan.unreadRules == [Self.path])
        #expect(throws: FolderWriteError.self) {
            try FolderWriter.setRule(true, for: "検討中", in: self.budget)
        }
        #expect(try Data(contentsOf: file) == data)
    }

    @Test("予算のフォルダが無ければ、何も作らずに失敗する")
    func missingBudget() throws {
        let missing = root.appending(path: "科研費B_5万円")
        #expect(throws: FolderWriteError.sourceMissing) {
            try FolderWriter.setRule(true, for: "検討中", in: missing)
        }
        #expect(!FileManager.default.fileExists(atPath: missing.path))
    }

    @Test("段階や案件の中にある同じ名前のファイルは読まない")
    func insideStage() throws {
        for path in ["20_発注済", "20_発注済/電球_500円"] {
            try Data("発注済: 引かない\n".utf8).write(to: budget.appending(path: "\(path)/残額の計算.txt"))
        }
        let scan = try scan()
        #expect(scan.rules.isEmpty)
        #expect(scan.unreadRules.isEmpty)
    }
}
