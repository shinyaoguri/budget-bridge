import AppKit
import BudgetBridgeCore
import SwiftUI

/// 段階ごとのカンバン。完了と見送りは畳んでおく
struct BoardView: View {
    @Environment(LedgerStore.self) private var store
    let board: Board
    /// まだ中を読めていないフォルダがあるか
    let hasUnread: Bool
    @Binding var selectedCase: FolderPath?
    /// この列に新しい案件を作る
    let create: (Board.Column.ID) -> Void
    let createBudget: () -> Void
    /// 書類を入れた新しい案件を、この列に作る
    let importDocuments: ([URL], Board.Column.ID) -> Void
    @State private var opened: Set<Board.Column.ID> = []

    var body: some View {
        if board.columns.isEmpty {
            EmptyBoardView(hasUnread: hasUnread, createBudget: createBudget)
        } else {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(board.columns) { column in
                        if isFolded(column) {
                            FoldedColumn(column: column) { opened.insert(column.id) }
                                .dropTarget {
                                    move($0, to: column)
                                } importDocuments: {
                                    importDocuments($0, column.id)
                                }
                        } else {
                            ColumnView(
                                column: column, selectedCase: $selectedCase, shownCase: shownCase,
                                move: { move($0, to: column) },
                                create: { create(column.id) },
                                fold: canFold(column) ? { fold(column) } : nil
                            )
                            .dropTarget {
                                move($0, to: column)
                            } importDocuments: {
                                importDocuments($0, column.id)
                            }
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private func move(_ items: [FolderPath], to column: Board.Column) {
        Task { await store.move(items, to: column.id) }
    }

    /// 詳細を開いている案件。この画面にカードが見えていなければ `nil`
    private var shownCase: FolderPath? {
        board.columns.contains { !isFolded($0) && $0.cards.contains { $0.id == selectedCase } }
            ? selectedCase : nil
    }

    private func fold(_ column: Board.Column) {
        opened.remove(column.id)
        // 見えないものを、選んだままにしない
        store.selection.remove(column.cards.map(\.id))
    }

    private func canFold(_ column: Board.Column) -> Bool { [.completed, .dismissed].contains(column.phase) }
    private func isFolded(_ column: Board.Column) -> Bool { canFold(column) && !opened.contains(column.id) }
}

/// 列が 1 つも無いときの案内
struct EmptyBoardView: View {
    let hasUnread: Bool
    var createBudget: () -> Void = {}

    var title: String { hasUnread ? "まだ取得できていないフォルダがあります" : "段階のフォルダが見つかりません" }

    var explanation: String {
        hasUnread
            ? "取得が終わると、ここに段階が並びます。上の「未取得」を押すと、どのフォルダかが分かります。"
            : "予算を作ると、「10_検討中」「20_発注済」「80_完了」のような段階のフォルダもでき、ここに並びます。Finder で作ったものも読めます。"
    }

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: hasUnread ? "icloud.and.arrow.down" : "rectangle.split.3x1")
        } description: {
            Text(explanation)
        } actions: {
            if !hasUnread {
                Button("予算を作る…", action: createBudget).buttonStyle(.borderedProminent)
            }
        }
        // 広げないと、上の帯ごと画面の中ほどへ寄せられる
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct FoldedColumn: View {
    let column: Board.Column
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 6) {
                Image(systemName: "chevron.right")
                Text(column.name).font(.headline)
                Text("\(column.cards.count) 件").foregroundStyle(.secondary)
            }
            .padding(12).frame(minWidth: 90)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(column.name) \(column.cards.count) 件を開く")
    }
}

private struct ColumnView: View {
    @Environment(LedgerStore.self) private var store
    let column: Board.Column
    @Binding var selectedCase: FolderPath?
    /// 詳細を開いていて、カードも見えている案件
    let shownCase: FolderPath?
    /// 案件をこの列へ移す
    let move: ([FolderPath]) -> Void
    let create: () -> Void
    /// 畳めない列では `nil`
    let fold: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(column.name).font(.headline)
                Text("\(column.cards.count)").foregroundStyle(.secondary)
                Spacer()
                Button("\(column.name)に新しい案件を作る", systemImage: "plus", action: create)
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
                    .help("この段階に新しい案件を作る")
                if let fold {
                    Button("畳む", systemImage: "chevron.left", action: fold)
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(column.cards) { card in
                        Button {
                            click(card)
                        } label: {
                            CardView(card: card, isSelected: isSelected(card))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(isSelected(card) ? .isSelected : [])
                        .accessibilityAction(
                            named: store.selection.items.contains(card.id) ? "選択から外す" : "選択に加える"
                        ) { store.selection.toggle(card.id, opened: shownCase) }
                        .draggable(CaseReference(dragged(with: card))) {
                            DragPreview(card: card, count: dragged(with: card).count)
                        }
                        .contextMenu { menu(for: card) }
                        .dropTarget(cornerRadius: 8, isInside: true, move: move) { documents in
                            // Finder から落とした後、そのまま内容を直せるようにする
                            NSApp.activate()
                            Task { await store.addDocuments(documents, to: card.id) }
                        }
                    }
                }
            }
        }
        .padding(12).frame(width: 250)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}

extension ColumnView {
    /// ⌘ で 1 件ずつ、⇧ で範囲を選ぶ。どちらも、開いている詳細には触れない
    private func click(_ card: Board.Card) {
        let modifiers = NSApp.currentEvent?.modifierFlags ?? []
        if modifiers.contains(.command) {
            store.selection.toggle(card.id, opened: shownCase)
        } else if modifiers.contains(.shift) {
            store.selection.extend(to: card.id, in: column.cards.map(\.id), opened: shownCase)
        } else {
            store.selection.clear()
            selectedCase = card.id
        }
    }

    private func isSelected(_ card: Board.Card) -> Bool {
        store.selection.isEmpty ? selectedCase == card.id : store.selection.items.contains(card.id)
    }

    /// 選んだものをドラッグしたら、選んだもの全部を運ぶ
    private func dragged(with card: Board.Card) -> [FolderPath] {
        guard store.selection.items.contains(card.id) else { return [card.id] }
        return (store.ledger?.cards ?? []).map(\.id).filter { store.selection.items.contains($0) }
    }

    @ViewBuilder private func menu(for card: Board.Card) -> some View {
        let items = store.selection.items
        if items.count > 1, items.contains(card.id) {
            Section("選んだ \(items.count) 件") { MoveManyMenu(items: items) }
        } else {
            MoveMenu(card: card)
            Divider()
            Button("管理の対象にしない") { Task { await store.setExcluded(true, card.id) } }
        }
    }
}

private struct DragPreview: View {
    let card: Board.Card
    let count: Int

    var body: some View {
        CardView(card: card, isSelected: true).frame(width: 226)
            .overlay(alignment: .topTrailing) {
                if count > 1 {
                    Text("\(count)").font(.callout.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2).background(.red, in: .capsule)
                }
            }
    }
}

private struct CardView: View {
    let card: Board.Card
    let isSelected: Bool

    private var name: CaseName { card.item.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name.title.isEmpty ? "件名なし" : name.title).lineLimit(3)
            HStack {
                if let amount = name.amount {
                    Text((amount.isApproximate ? "約" : "") + amount.yen.yenText).monospacedDigit()
                } else {
                    Text("金額なし").foregroundStyle(.secondary)
                }
                Spacer()
                if let date = name.date {
                    Text(date.text).foregroundStyle(.secondary).monospacedDigit()
                } else if card.item.isMissingDate {
                    Text("日付なし").foregroundStyle(.orange)
                }
            }
            .font(.callout)
            HStack(spacing: 6) {
                Text([card.budgetName, card.item.flow].compactMap(\.self).joined(separator: " / "))
                ForEach(name.labels, id: \.self) { Text("#\($0)") }
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            if !card.item.issues.isEmpty {
                Label("確認が必要", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(.background, in: .rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(
                    isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator),
                    lineWidth: isSelected ? 2 : 1)
        }
        .contentShape(.rect)
    }
}
