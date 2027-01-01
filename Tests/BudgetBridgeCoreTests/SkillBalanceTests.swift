import Foundation
import Testing

@testable import BudgetBridgeCore

/// スマホの AI 向けのスキル (plugins/budget-bridge/) が答える残額と、アプリの残額が同じか。
/// 例は scripts/tests/skill_test.py と共用する。
@Suite struct SkillBalanceTests {
    private struct Example: Decodable {
        let note: String
        let folders: [String]
        let files: [String]?
        let budgets: [Expected]
    }

    private struct Expected: Decodable {
        let path: String
        /// 無ければ、残額を計算しない
        let budget: Int?
        let deducted: Int
        let notDeducted: Int
        let considering: Int
        let consideringUncounted: Int
        let uncounted: [String]
    }

    /// `2026年度/科研費A_10万円/20_発注済` のような場所
    private struct Item {
        let parts: [String]
        let isFile: Bool
    }

    private static func nodes(_ items: [Item]) -> [FolderNode] {
        Dictionary(grouping: items.filter { !$0.parts.isEmpty }, by: { $0.parts[0] })
            .sorted { $0.key < $1.key }
            .map { name, items -> FolderNode in
                if items.contains(where: { $0.isFile && $0.parts.count == 1 }) { return .file(name) }
                let inside = items.map { Item(parts: Array($0.parts.dropFirst()), isFile: $0.isFile) }
                return .folder(name, nodes(inside))
            }
    }

    private static func parts(_ path: String) -> [String] { path.split(separator: "/").map(String.init) }

    @Test func スキルの答える残額と同じになる() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../scripts/tests/skill-balances.json")
        let examples = try JSONDecoder().decode([Example].self, from: Data(contentsOf: url))
        #expect(!examples.isEmpty)
        for example in examples {
            let folders = example.folders.map { Item(parts: Self.parts($0), isFile: false) }
            let files = (example.files ?? []).map { Item(parts: Self.parts($0), isFile: true) }
            let ledger = Ledger.read(root: .folder("研究費", Self.nodes(folders + files)))
            let paths = Set(example.budgets.map { FolderPath(Self.parts($0.path)) })
            #expect(Set(ledger.budgets.map(\.path)) == paths, "\(example.note)")
            for expected in example.budgets {
                let path = FolderPath(Self.parts(expected.path))
                let budget = try #require(ledger.budgets.first { $0.path == path }, "\(example.note)")
                let balance = ledger.balance(of: budget)
                #expect(balance?.budget == expected.budget, "\(example.note)")
                guard let balance else { continue }
                #expect(balance.deducted == expected.deducted, "\(example.note)")
                #expect(balance.notDeducted == expected.notDeducted, "\(example.note)")
                #expect(balance.considering == expected.considering, "\(example.note)")
                #expect(balance.consideringUncounted == expected.consideringUncounted, "\(example.note)")
                #expect(
                    Set(balance.uncounted) == Set(expected.uncounted.map { FolderPath(Self.parts($0)) }),
                    "\(example.note)")
            }
        }
    }
}
