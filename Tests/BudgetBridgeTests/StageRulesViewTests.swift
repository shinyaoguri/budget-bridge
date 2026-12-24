import BudgetBridgeCore
import Foundation
import SwiftUI
import Testing

@testable import BudgetBridge

@MainActor @Suite struct StageRulesViewTests {
    @Test("標準の段階は、折り返さずに 1 行で出る")
    func standardStagesFitInOneLine() async throws {
        let standard = try #require(Stage.folderNames(for: NewBudget.standardStages.map { ($0, nil, true) }))
        // 折り返しようのない 1 文字の名前
        let short = try #require(Stage.folderNames(for: "あいうえおかきくけこ".map { (String($0), nil, true) }))
        try #require(short.count == standard.count)
        #expect(try await height(stages: standard) == height(stages: short))
    }

    private func height(stages: [String]) async throws -> CGFloat {
        let root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "科研費A_10万円")
        for stage in stages {
            try FileManager.default.createDirectory(
                at: folder.appending(path: stage), withIntermediateDirectories: true)
        }
        let defaults = try #require(UserDefaults(suiteName: "StageRulesViewTests-\(UUID().uuidString)"))
        let store = LedgerStore(defaults: defaults)
        await store.choose(root)

        let budget = try #require(store.ledger?.budgets.first)
        try #require(budget.stageRules.count == stages.count)
        let view = StageRulesView(budget: budget).environment(store)
        return NSHostingController(rootView: view)
            .sizeThatFits(in: CGSize(width: 1000, height: CGFloat.greatestFiniteMagnitude)).height
    }
}
