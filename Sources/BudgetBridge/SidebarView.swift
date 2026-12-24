import BudgetBridgeCore
import SwiftUI

/// まとまりごとの予算と残額。輪の付いた行が予算で、付いていない見出しがまとまり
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
                // 名前の順に並ぶので、サマリーと同じく、新しいものを上にする
                ForEach(ledger.periodGroups.reversed(), id: \.path) { period in
                    Section(isExpanded: isExpanded(period.path)) {
                        ForEach(period.budgets, id: \.path) { budget in
                            BudgetRow(
                                budget: budget, balance: ledger.balance(of: budget),
                                groups: BudgetCommand.groups(for: budget, among: period.budgets),
                                isSelected: selection == .budget(budget.path),
                                isChoosingStages: isChoosingStages(of: budget),
                                perform: { perform($0, on: budget) }
                            )
                            .dropTarget(cornerRadius: Look.controlRadius) {
                                move($0, to: budget)
                            } importDocuments: {
                                importDocuments($0, budget.path)
                            }
                            .tag(BudgetSelection.budget(budget.path))
                        }
                        .onMove { source, destination in
                            var budgets = period.budgets.map(\.path)
                            budgets.move(fromOffsets: source, toOffset: destination)
                            store.arrange(budgets, in: period.path)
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
                            if store.budgetOrder.isArranged(in: period.path) {
                                Button("予算を名前の順に戻す", systemImage: "arrow.up.arrow.down") {
                                    store.arrange([], in: period.path)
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
            let memo = store.ledger?.budgetMemos[budget.path]
            if let edit = BudgetEdit(budget, memo: memo) { editFolder(.budget(edit)) }
        case .stageRules: stageRulesBudget = budget.path
        case .moveUp: store.shift(budget.path, by: -1)
        case .moveDown: store.shift(budget.path, by: 1)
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

/// まとまりの見出し。1 つの予算に見えないよう、輪や内訳は出さず、名前と合計だけを 1 行に置く。
/// 畳んでいる間は、隠れている予算の数も出す
private struct PeriodHeader: View {
    let period: PeriodGroup
    let isCollapsed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            // 幅が狭ければ、合計を切らずに次の行へ送る
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    name
                    Spacer(minLength: 8)
                    total
                }
                VStack(alignment: .leading, spacing: 1) {
                    name
                    total
                }
            }
            // 見出しの中の文字は 1 行に切られるので、断りごとに分け、幅が狭ければ折り返す
            ForEach(period.total == nil ? [] : period.totalNotes, id: \.self) { note in
                Text(note).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        // 見出しは行より右まで広がるので、予算の行の右端に揃える
        .padding(.trailing, 14).padding(.bottom, 2)
        .accessibilityElement(children: .combine)
    }

    private var name: some View {
        HStack(spacing: 4) {
            Text(period.displayName).font(.subheadline.weight(.semibold))
            if isCollapsed { Text("\(period.budgets.count) 件").font(.caption).monospacedDigit() }
            if period.needsAttention {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
                    .help("残額がマイナスか不完全の予算があります")
                    .accessibilityLabel("残額がマイナスか不完全の予算があります")
            }
        }
        .fixedSize()
    }

    @ViewBuilder private var total: some View {
        if let text = period.totalText {
            Text(text).font(.caption).monospacedDigit().foregroundStyle(.secondary).fixedSize()
        }
    }
}

/// 1 つの予算。左端の輪が、見出しではなく予算であることの目印になる
private struct BudgetRow: View {
    let budget: Budget
    let balance: Balance?
    let groups: [[BudgetCommand]]
    let isSelected: Bool
    @Binding var isChoosingStages: Bool
    let perform: (BudgetCommand) -> Void
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 10) {
            UsageRing(balance: balance)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline) {
                    Text(budget.name).lineLimit(2)
                    Spacer(minLength: 0)
                    if !groups.isEmpty { menu }
                }
                BudgetRowFigures(balance: balance)
            }
        }
        .padding(.vertical, 4)
        .contentShape(.rect)
        .onHover { isHovering = $0 }
        .contextMenu { BudgetMenu(groups: groups, perform: perform) }
    }

    private var menu: some View {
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

/// 残りと、予算のうちどれだけ引いたか。内訳は、予算を選ぶと `BudgetHeader` に出る
private struct BudgetRowFigures: View {
    let balance: Balance?
    /// 選ばれている行では背景がアクセント色になり、赤やオレンジの文字が読めない
    @Environment(\.backgroundProminence) private var prominence

    private func color(_ color: Color) -> Color { prominence == .increased ? .primary : color }

    var body: some View {
        if let balance {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("残り").font(.caption).foregroundStyle(.secondary)
                // 桁が多いときは、切らずに縮める
                Text(balance.remaining.yenText).font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(balance.remaining < 0 ? color(.red) : .primary)
            }
            Text(balance.usageText).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
            if let note = balance.incompleteNote {
                // 左の一覧の中の Label は、アイコンの分だけ字下げされて左端が揃わない
                HStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill").accessibilityHidden(true)
                    Text(note).lineLimit(nil).fixedSize(horizontal: false, vertical: true)
                }
                .font(.caption).foregroundStyle(color(.orange))
            }
        } else {
            Text("金額が無いので、残額は計算しません").font(.caption).foregroundStyle(.secondary)
        }
    }
}
