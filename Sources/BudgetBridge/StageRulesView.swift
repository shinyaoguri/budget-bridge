import BudgetBridgeCore
import SwiftUI

/// 予算ごとに、残額から引く段階を選ぶ。押すとすぐ、段階のフォルダの名前を変える
struct StageRulesView: View {
    @Environment(LedgerStore.self) private var store
    let budget: Budget
    /// 押してから読み直すまでの間、押したとおりに見せる
    @State private var pending: [StageRule.ID: Bool] = [:]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("残額から引く段階").font(.headline)
                Text(budget.name).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(budget.stageRules) { rule in
                    Toggle(rule.label, isOn: deducts(rule))
                        // 読み直すまでは前の名前しか分からないので、続けては変えられない
                        .disabled(rule.isUnclear || pending[rule.id] != nil)
                    if rule.isUnclear {
                        Label(
                            Review.Reason.unclosedStageMark.message,
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .font(.callout).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            Text("チェックを外した段階は、残額に入れません。段階のフォルダの名前を「(検討中)」のようにかっこで囲みます。")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        // 開く元のサイドバーから、1 行に縮める設定が引き継がれる
        .lineLimit(nil)
        .padding(16)
        // 標準の段階のいちばん長い名前が、1 行に収まる幅
        .frame(width: 250)
        .onChange(of: budget.stages) { pending = [:] }
    }

    private func deducts(_ rule: StageRule) -> Binding<Bool> {
        Binding {
            pending[rule.id] ?? rule.deducts
        } set: { new in
            pending[rule.id] = new
            Task {
                let isDone = await store.setDeducts(new, for: rule, in: budget)
                if !isDone { pending[rule.id] = nil }
            }
        }
    }
}
