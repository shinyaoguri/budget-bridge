import BudgetBridgeCore
import SwiftUI

/// まとまりごとの予算と残額
struct SidebarView: View {
    @Environment(LedgerStore.self) private var store
    @Binding var selection: BudgetSelection?
    let createBudget: () -> Void
    /// 書類を入れた新しい案件を、この予算に作る
    let importDocuments: ([URL], FolderPath) -> Void

    var body: some View {
        List(selection: $selection) {
            Label("すべての予算", systemImage: "tray.full").tag(BudgetSelection.all)
            if let ledger = store.ledger {
                ForEach(periods(in: ledger), id: \.path) { period in
                    Section(period.path.name ?? "予算") {
                        ForEach(period.budgets, id: \.path) { budget in
                            BudgetRow(budget: budget, balance: ledger.balance(of: budget))
                                .dropTarget(cornerRadius: 6) {
                                    move($0, to: budget)
                                } importDocuments: {
                                    importDocuments($0, budget.path)
                                }
                                .tag(BudgetSelection.budget(budget.path))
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

    private func periods(in ledger: Ledger) -> [(path: FolderPath, budgets: [Budget])] {
        var order: [FolderPath] = []
        var groups: [FolderPath: [Budget]] = [:]
        for budget in ledger.budgets {
            let period = budget.path.parent
            if groups[period] == nil { order.append(period) }
            groups[period, default: []].append(budget)
        }
        return order.map { ($0, groups[$0] ?? []) }
    }
}

private struct BudgetRow: View {
    let budget: Budget
    let balance: Balance?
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
                    row("確定", balance.settled)
                    row("未確定", balance.pending)
                    if balance.withheld > 0 { row("引いていない", balance.withheld) }
                    if balance.considering > 0 {
                        row("検討中", balance.considering)
                        row("すべて買うと", balance.remainingIfPurchased)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
                if budget.stageRules.contains(where: \.isChanged) {
                    Text("引く段階を既定から変えています").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Text("金額が無いので、残額は計算しません").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contextMenu {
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
