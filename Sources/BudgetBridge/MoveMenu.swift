import BudgetBridgeCore
import SwiftUI

/// カードの右クリックで、段階と予算を変えるメニュー
struct MoveMenu: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.amounts) private var amounts
    let card: LocatedCase

    var body: some View {
        ForEach(own?.stages(after: card.item) ?? [], id: \.path) { folder in
            Button {
                move(to: folder)
            } label: {
                StageLabel(name: "次へ: \(folder.stage.name)", branch: folder.stage.branch)
            }
        }
        Menu("段階を変える") {
            ForEach(own?.stages(inFlow: card.item.flow) ?? [], id: \.path) { folder in
                Button {
                    move(to: folder)
                } label: {
                    StageLabel(name: folder.stage.name, branch: folder.stage.branch)
                }
                .disabled(folder.path == card.id.parent)
            }
        }
        Menu("予算を変える") {
            ForEach(budgets, id: \.path) { budget in
                Button(amounts.hiding(in: budget.title)) {
                    Task {
                        await store.move(card.id, to: StageName(card.item.stage), inBudget: budget.path)
                    }
                }
                .disabled(budget.path == card.budgetPath)
            }
        }
    }

    private var budgets: [Budget] { store.ledger?.budgets ?? [] }

    private var own: Budget? { budgets.first { $0.path == card.budgetPath } }

    private func move(to folder: StageFolder) {
        Task { await store.apply(Move(item: card.id, stage: folder.path)) }
    }
}

/// 詳細で、取引のある予算と段階を見せる欄。選ぶとすぐに移す
struct PlacementPickers: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.amounts) private var amounts
    let card: LocatedCase

    var body: some View {
        Picker("予算", selection: budget) {
            ForEach(budgets, id: \.path) { Text(amounts.hiding(in: $0.title)).tag($0.path) }
        }
        if let flow = card.item.flow { LabeledContent("流れ", value: flow) }
        Picker("段階", selection: stage) {
            ForEach(stages, id: \.path) { folder in
                StageLabel(name: folder.stage.name, branch: folder.stage.branch).tag(folder.path)
            }
        }
    }

    private var budgets: [Budget] { store.ledger?.budgets ?? [] }

    private var stages: [StageFolder] {
        budgets.first { $0.path == card.budgetPath }?.stages(inFlow: card.item.flow) ?? []
    }

    // 選んだ値は持たず、取引が実際にある場所だけを見せる。移せなければ元の値のまま残る
    private var budget: Binding<FolderPath> {
        Binding(
            get: { card.budgetPath },
            set: { path in
                Task { await store.move(card.id, to: StageName(card.item.stage), inBudget: path) }
            })
    }

    private var stage: Binding<FolderPath> {
        Binding(
            get: { card.id.parent },
            set: { path in Task { await store.apply(Move(item: card.id, stage: path)) } })
    }
}

/// 選んだ取引の、段階と予算をまとめて変えるメニュー。選べるのは、カンバンに出ている予算の取引だけ
struct MoveManyMenu: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.amounts) private var amounts
    let items: Set<FolderPath>

    var body: some View {
        Menu("段階を変える") {
            ForEach(columns) { column in
                Button {
                    move(to: column.id)
                } label: {
                    StageLabel(name: column.name, branch: column.branch)
                }
                .disabled(cases.allSatisfy { StageName($0.stage) == column.id })
            }
        }
        Menu("予算を変える") {
            ForEach(store.ledger?.budgets ?? [], id: \.path) { budget in
                Button(amounts.hiding(in: budget.title)) { move(to: nil, inBudget: budget.path) }
                    .disabled(budget.path == store.selectedBudget?.path)
            }
        }
    }

    private func move(to column: StageName?, inBudget budget: FolderPath? = nil) {
        // 画面と同じ並びで動かす
        let ordered = cases.map(\.path)
        Task { await store.move(ordered, to: column, inBudget: budget) }
    }

    private var cases: [Case] { (store.selectedBudget?.cases ?? []).filter { items.contains($0.path) } }

    private var columns: [Board.Column] { store.selectedBudget.map { Board(budget: $0).columns } ?? [] }
}

/// 選んでいる件数と、まとめて行う操作
struct SelectionBar: View {
    @Environment(LedgerStore.self) private var store

    var body: some View {
        HStack(spacing: 12) {
            Text("\(store.selection.items.count) 件を選択中").font(.headline)
            MoveManyMenu(items: store.selection.items).fixedSize()
            Spacer()
            Button("選択をやめる") { store.selection.clear() }.keyboardShortcut(.cancelAction)
        }
        .barPadding()
        .background(.tint.opacity(0.12))
    }
}

extension Budget {
    /// 年度が違うだけの同じ名前の予算を見分けられるようにした名前
    var title: String { [period, name].compactMap(\.self).joined(separator: " / ") }
}
