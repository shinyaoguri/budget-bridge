import BudgetBridgeCore
import SwiftUI

/// 予算ごとに、残額から引く段階を選ぶ。押すとすぐ保存する
struct BalanceRulesView: View {
    @Environment(LedgerStore.self) private var store
    let budget: Budget
    /// 押してから読み直すまでの間、押したとおりに見せる
    @State private var pending: [String: Bool] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("残額から引く段階").font(.headline)
                Text(budget.name).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(budget.stageRules) { rule in
                    HStack(alignment: .firstTextBaseline) {
                        Toggle(rule.name, isOn: deducts(rule))
                        Spacer(minLength: 16)
                        if rule.isChanged {
                            Text("既定から変更").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .disabled(isUnread)
            ForEach(problems, id: \.self) { problem in
                HStack(alignment: .firstTextBaseline) {
                    Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    if case .missingStage(let stage) = problem {
                        Button("消す") { Task { await store.removeRule(for: stage, in: budget) } }
                            .help("「\(BalanceRules.fileName)」から、この段階の行を消します")
                    }
                }
                .font(.callout)
            }
            if isUnread {
                Label("設定をまだ読めていないので、変えられません", systemImage: "icloud.and.arrow.down")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Text("この予算だけの設定です。予算のフォルダの「\(BalanceRules.fileName)」に保存します。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("既定に戻す") { Task { await store.resetRules(of: budget) } }
                .disabled(isUnread || budget.writtenRules.isEmpty)
        }
        // 開く元のサイドバーから、1 行に縮める設定が引き継がれる
        .lineLimit(nil)
        .padding(16)
        // 標準の段階のいちばん長い名前と「既定から変更」が、1 行に収まる幅。英語の環境では字体が変わり、少し広く要る
        .frame(width: 250)
        .onChange(of: budget.rules) { pending = [:] }
    }

    private func deducts(_ rule: StageRule) -> Binding<Bool> {
        Binding {
            pending[rule.name] ?? rule.deducts
        } set: { new in
            pending[rule.name] = new
            Task {
                let isDone = await store.setDeducts(new, stage: rule.name, in: budget)
                if !isDone { pending[rule.name] = nil }
            }
        }
    }

    private var file: FolderPath { FolderPath(budget.path.components + [BalanceRules.fileName]) }

    private var isUnread: Bool { store.ledger?.unread.contains(file) == true }

    private var problems: [BalanceRules.Problem] {
        store.ledger?.reviews.lazy.compactMap { review -> [BalanceRules.Problem]? in
            guard review.path == file, case .balanceRules(let problems) = review.reason else { return nil }
            return problems
        }.first ?? []
    }
}
