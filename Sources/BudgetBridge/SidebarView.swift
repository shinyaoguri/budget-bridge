import BudgetBridgeCore
import SwiftUI

/// まとまりごとの予算と残額
struct SidebarView: View {
    @Environment(LedgerStore.self) private var store
    @Binding var selection: BudgetSelection?
    let createBudget: () -> Void
    /// 書類を入れた新しい案件を、この予算に作る
    let importDocuments: ([URL], FolderPath) -> Void
    let editFolder: (FolderEdit) -> Void

    var body: some View {
        List(selection: $selection) {
            Label("すべての予算", systemImage: "tray.full").tag(BudgetSelection.all)
            if let ledger = store.ledger {
                ForEach(ledger.periodGroups, id: \.path) { period in
                    Section(isExpanded: isExpanded(period.path)) {
                        ForEach(period.budgets, id: \.path) { budget in
                            BudgetRow(
                                budget: budget, balance: ledger.balance(of: budget),
                                editBudget: BudgetEdit(budget).map { edit in { editFolder(.budget(edit)) } }
                            )
                            .dropTarget(cornerRadius: 6) {
                                move($0, to: budget)
                            } importDocuments: {
                                importDocuments($0, budget.path)
                            }
                            .tag(BudgetSelection.budget(budget.path))
                        }
                    } header: {
                        PeriodHeader(
                            period: period, isCollapsed: store.collapsedPeriods.contains(period.path)
                        )
                        .contextMenu {
                            if let rename = PeriodRename(period.path) {
                                Button("まとまりの名前を変える…", systemImage: "pencil") {
                                    editFolder(.period(rename))
                                }
                            }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom, alignment: .leading) {
            Button("予算を作る…", systemImage: "plus", action: createBudget)
                .buttonStyle(.borderless).padding(12)
                .disabled(store.ledger == nil)
        }
    }

    /// 段階はそのままで、予算だけを変える
    private func move(_ items: [FolderPath], to budget: Budget) {
        Task { await store.move(items, to: nil, inBudget: budget.path) }
    }

    private func isExpanded(_ period: FolderPath) -> Binding<Bool> {
        Binding(
            get: { !store.collapsedPeriods.contains(period) },
            set: { store.setCollapsed(!$0, period: period) })
    }
}

/// まとまりの名前。畳んでいる間は、隠れている予算のことも知らせる
private struct PeriodHeader: View {
    let period: PeriodGroup
    let isCollapsed: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(period.path.name ?? "予算")
            if isCollapsed {
                Text("\(period.budgets.count) 件").monospacedDigit()
                if period.needsAttention {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help("残額がマイナスか不完全の予算があります")
                        .accessibilityLabel("残額がマイナスか不完全の予算があります")
                }
            }
        }
    }
}

private struct BudgetRow: View {
    let budget: Budget
    let balance: Balance?
    /// 変えられない予算なら `nil`
    let editBudget: (() -> Void)?
    @State private var isChoosingStages = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(budget.name).lineLimit(2)
            if let balance {
                HStack(alignment: .firstTextBaseline) {
                    Text("残り")
                        .font(.caption).foregroundStyle(.secondary)
                    Text(balance.remaining.yenText)
                        .font(.title3.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(balance.remaining < 0 ? .red : .primary)
                    Spacer(minLength: 0)
                    Button("残額から引く段階…", systemImage: "checklist") { isChoosingStages = true }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                        .help("残額から引く段階を選びます")
                        .popover(isPresented: $isChoosingStages, arrowEdge: .trailing) {
                            BalanceRulesView(budget: budget)
                        }
                }
                if balance.isIncomplete {
                    Label(
                        "不完全: 数えていないもの \(balance.uncounted.count) 件",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.caption).foregroundStyle(.orange)
                }
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 1) {
                    row("予算", balance.budget)
                    row("引いた額", balance.deducted)
                    if balance.notDeducted > 0 { row("引いていない", balance.notDeducted) }
                }
                .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("金額が無いので、残額は計算しません").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
            if let editBudget { Button("予算を編集…", systemImage: "pencil", action: editBudget) }
            if balance != nil {
                Button("残額から引く段階…", systemImage: "checklist") { isChoosingStages = true }
            }
        }
    }

    private func row(_ label: String, _ yen: Int) -> some View {
        GridRow {
            Text(label)
            Text(yen.yenText).monospacedDigit().gridColumnAlignment(.trailing)
        }
    }
}
