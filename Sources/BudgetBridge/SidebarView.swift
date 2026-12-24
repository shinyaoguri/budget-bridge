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
    /// 残額から引く段階を選んでいる予算
    @State private var stageRulesBudget: FolderPath?
    /// ゴミ箱へ移すかを確かめている予算
    @State private var budgetToDelete: Budget?

    var body: some View {
        List(selection: $selection) {
            Label("すべての予算", systemImage: "chart.bar.xaxis").tag(BudgetSelection.all)
            if let ledger = store.ledger {
                ForEach(ledger.periodGroups, id: \.path) { period in
                    Section(isExpanded: isExpanded(period.path)) {
                        ForEach(period.budgets, id: \.path) { budget in
                            BudgetRow(
                                budget: budget, balance: ledger.balance(of: budget),
                                isSelected: selection == .budget(budget.path),
                                isChoosingStages: isChoosingStages(of: budget),
                                perform: { perform($0, on: budget) }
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
        .alert(
            deletionWarning?.title ?? "", isPresented: isConfirmingDeletion, presenting: budgetToDelete
        ) { budget in
            Button("ゴミ箱に入れる", role: .destructive) { Task { await store.delete(budget) } }
            // 既定のボタンにすると、Esc で閉じられなくなる。このままでも Return では消えない
            Button("キャンセル", role: .cancel) {}
        } message: { _ in
            Text(deletionWarning?.message ?? "")
        }
    }

    private func perform(_ command: BudgetCommand, on budget: Budget) {
        switch command {
        case .edit:
            if let edit = BudgetEdit(budget) { editFolder(.budget(edit)) }
        case .stageRules: stageRulesBudget = budget.path
        case .delete: budgetToDelete = budget
        }
    }

    private var deletionWarning: BudgetDeletionWarning? {
        budgetToDelete.map { BudgetDeletionWarning($0, in: store.ledger ?? Ledger()) }
    }

    private var isConfirmingDeletion: Binding<Bool> {
        Binding(get: { budgetToDelete != nil }, set: { if !$0 { budgetToDelete = nil } })
    }

    private func isChoosingStages(of budget: Budget) -> Binding<Bool> {
        Binding(
            get: { stageRulesBudget == budget.path },
            set: { stageRulesBudget = $0 ? budget.path : nil })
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

/// まとまりの名前と、中の予算の合計。畳んでいる間は、隠れている予算の数も出す
private struct PeriodHeader: View {
    let period: PeriodGroup
    let isCollapsed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Text(period.displayName)
                if isCollapsed { Text("\(period.budgets.count) 件").monospacedDigit() }
                if period.needsAttention {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help("残額がマイナスか不完全の予算があります")
                        .accessibilityLabel("残額がマイナスか不完全の予算があります")
                }
            }
            if let total = period.total { PeriodTotalView(total: total, notes: period.totalNotes) }
        }
    }
}

private struct PeriodTotalView: View {
    let total: Balance
    let notes: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // 見出しは行より右まで広がるので、予算の行の輪と縦に揃える
            BalanceFigures(label: "残りの合計", balance: total, font: .body, showsNotDeducted: false)
                .padding(.trailing, 14)
            // 見出しの中の文字は 1 行に切られるので、断りごとに分け、幅が狭ければ折り返す
            ForEach(notes, id: \.self) { note in
                Text(note).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(.orange)
            }
        }
        .font(.caption)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
    }
}

/// 残りと内訳を左に、使った割合の輪を右に置く。予算の行とまとまりの見出しで、同じ配置にする
private struct BalanceFigures: View {
    let label: String
    let balance: Balance
    /// 残りの金額の大きさ
    let font: Font
    let showsNotDeducted: Bool

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline) {
                    Text(label).foregroundStyle(.secondary)
                    // 桁が多くて輪に当たるときは、切らずに縮める
                    Text(balance.remaining.yenText)
                        .font(font.weight(.semibold)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(balance.remaining < 0 ? .red : .primary)
                }
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 1) {
                    row("予算", balance.budget)
                    row("引いた額", balance.deducted)
                    if showsNotDeducted, balance.notDeducted > 0 { row("引いていない", balance.notDeducted) }
                }
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            UsageRing(balance: balance)
        }
        .font(.caption)
    }

    private func row(_ label: String, _ yen: Int) -> some View {
        GridRow {
            Text(label)
            Text(yen.yenText).monospacedDigit().gridColumnAlignment(.trailing)
        }
    }
}

private struct BudgetRow: View {
    let budget: Budget
    let balance: Balance?
    let isSelected: Bool
    @Binding var isChoosingStages: Bool
    let perform: (BudgetCommand) -> Void
    @State private var isHovering = false

    private var groups: [[BudgetCommand]] { BudgetCommand.groups(for: budget) }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
                Text(budget.name).lineLimit(2)
                Spacer(minLength: 0)
                if !groups.isEmpty {
                    Menu {
                        BudgetMenu(groups: groups, perform: perform)
                    } label: {
                        Label("予算の操作", systemImage: "ellipsis").labelStyle(.iconOnly)
                    }
                    .menuStyle(.button).buttonStyle(.borderless).menuIndicator(.hidden).fixedSize()
                    .help("予算の操作")
                    // 場所は空けておく。出入りで名前の折り返しが変わると、行の高さが動く
                    .opacity(isSelected || isHovering || isChoosingStages ? 1 : 0)
                    .popover(isPresented: $isChoosingStages, arrowEdge: .trailing) {
                        StageRulesView(budget: budget)
                    }
                }
            }
            if let balance {
                BalanceFigures(label: "残り", balance: balance, font: .title3, showsNotDeducted: true)
                if let note = balance.incompleteNote {
                    // 左の一覧の中の Label は、アイコンの分だけ字下げされて左端が揃わない
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
                        Text(note).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.caption).foregroundStyle(.orange)
                }
            } else {
                Text("金額が無いので、残額は計算しません").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .contextMenu { BudgetMenu(groups: groups, perform: perform) }
    }
}
