import BudgetBridgeCore
import SwiftUI

/// 段階と予算を変えるメニュー。右クリックと詳細の両方で使う
struct MoveMenu: View {
    @Environment(LedgerStore.self) private var store
    let card: Board.Card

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
                Button(budget.title) {
                    Task {
                        await store.move(card.id, to: Board.Column.ID(card.item.stage), inBudget: budget.path)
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

/// 選んだ案件の、段階と予算をまとめて変えるメニュー
struct MoveManyMenu: View {
    @Environment(LedgerStore.self) private var store
    let items: Set<FolderPath>

    var body: some View {
        Menu("段階を変える") {
            ForEach(columns) { column in
                Button {
                    move(to: column.id)
                } label: {
                    StageLabel(name: column.name, branch: column.branch)
                }
                .disabled(cards.allSatisfy { Board.Column.ID($0.item.stage) == column.id })
            }
        }
        Menu("予算を変える") {
            ForEach(store.ledger?.budgets ?? [], id: \.path) { budget in
                Button(budget.title) { move(to: nil, inBudget: budget.path) }
                    .disabled(cards.allSatisfy { $0.budgetPath == budget.path })
            }
        }
    }

    private func move(to column: Board.Column.ID?, inBudget budget: FolderPath? = nil) {
        // 画面と同じ並びで動かす
        let ordered = cards.map(\.id)
        Task { await store.move(ordered, to: column, inBudget: budget) }
    }

    private var cards: [Board.Card] { (store.ledger?.cards ?? []).filter { items.contains($0.id) } }

    /// 選んだ案件のある予算の、すべての段階
    private var columns: [Board.Column] {
        let paths = Set(cards.map(\.budgetPath))
        return Board(budgets: (store.ledger?.budgets ?? []).filter { paths.contains($0.path) }).columns
    }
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
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.tint.opacity(0.12))
    }
}

extension Budget {
    /// 年度が違うだけの同じ名前の予算を見分けられるようにした名前
    var title: String { [period, name].compactMap(\.self).joined(separator: " / ") }
}
