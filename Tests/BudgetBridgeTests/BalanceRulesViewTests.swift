import BudgetBridgeCore
import Foundation
import SwiftUI
import Testing

@testable import BudgetBridge

@MainActor @Suite struct BalanceRulesViewTests {
    @Test("標準の段階は、既定から変えた印が付いても折り返さない")
    func standardStagesFitInOneLine() async throws {
        let standard = NewBudget.standardStages
        // 番号は同じで、折り返しようのない 1 文字の名前
        let short = zip(standard, "あいうえおかきくけ").map { "\($0.prefix(3))\($1)" }
        try #require(short.count == standard.count)
        #expect(try await height(stages: standard) == height(stages: short))
    }

    /// すべての段階を既定から変えた予算で、画面の高さを測る
    private func height(stages: [String]) async throws -> CGFloat {
        let root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "科研費A_10万円")
        for stage in stages {
            try FileManager.default.createDirectory(
                at: folder.appending(path: stage), withIntermediateDirectories: true)
        }
        let defaults = try #require(UserDefaults(suiteName: "BalanceRulesViewTests-\(UUID().uuidString)"))
        let store = LedgerStore(defaults: defaults)
        await store.choose(root)
        let lines = try #require(store.ledger?.budgets.first).stageRules
            .map { "\($0.name): \($0.deducts ? "引かない" : "引く")" }
        try Data(lines.joined(separator: "\n").utf8).write(to: folder.appending(path: "残額の計算.txt"))
        await store.choose(root)

        let budget = try #require(store.ledger?.budgets.first)
        try #require(budget.stageRules.count == stages.count && budget.stageRules.allSatisfy(\.isChanged))
        let view = BalanceRulesView(budget: budget).environment(store)
        return NSHostingController(rootView: view)
            .sizeThatFits(in: CGSize(width: 1000, height: CGFloat.greatestFiniteMagnitude)).height
    }
}
