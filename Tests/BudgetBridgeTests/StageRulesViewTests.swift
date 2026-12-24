import BudgetBridgeCore
import Foundation
import SwiftUI
import Testing

@testable import BudgetBridge

@MainActor @Suite struct StageRulesViewTests {
    @Test("よく使う段階は、折り返さずに 1 行で出る")
    func standardStagesFitInOneLine() async throws {
        // 前の版の標準の段階を含めて、よく使う長い名前
        let names = NewBudget.standardStages.map(\.name) + ["カード処理待", "事務提出済", "財務システム確認済"]
        let standard = try #require(Stage.folderNames(for: names.map { ($0, nil, true) }))
        // 折り返しようのない 1 文字の名前
        let short = try #require(Stage.folderNames(for: "あいうえおかき".map { (String($0), nil, true) }))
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
