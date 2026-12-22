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
    @State private var opened: Set<Board.Column.ID> = []

    var body: some View {
        if board.columns.isEmpty {
            EmptyBoardView(hasUnread: hasUnread)
        } else {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(board.columns) { column in
                        if isFolded(column) {
                            FoldedColumn(column: column) { opened.insert(column.id) }
                                .caseDropTarget { move($0, to: column) }
                        } else {
                            ColumnView(
                                column: column, selectedCase: $selectedCase,
                                create: { create(column.id) },
                                fold: canFold(column) ? { opened.remove(column.id) } : nil
                            )
                            .caseDropTarget { move($0, to: column) }
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private func move(_ item: FolderPath, to column: Board.Column) {
        Task { await store.move(item, to: column.id) }
    }

    private func canFold(_ column: Board.Column) -> Bool { [.completed, .dismissed].contains(column.phase) }
    private func isFolded(_ column: Board.Column) -> Bool { canFold(column) && !opened.contains(column.id) }
}

/// 列が 1 つも無いときの案内
struct EmptyBoardView: View {
    let hasUnread: Bool

    var title: String { hasUnread ? "まだ取得できていないフォルダがあります" : "段階のフォルダが見つかりません" }

    var explanation: String {
        hasUnread
            ? "取得が終わると、ここに段階が並びます。上の「未取得」を押すと、どのフォルダかが分かります。"
            : "予算のフォルダの中に「10_検討中」「20_発注済」「80_完了」のようなフォルダを作ると、ここに並びます。"
    }

    var body: some View {
        ContentUnavailableView(
            title, systemImage: hasUnread ? "icloud.and.arrow.down" : "rectangle.split.3x1",
            description: Text(explanation)
        )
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
                            selectedCase = card.id
                        } label: {
                            CardView(card: card, isSelected: selectedCase == card.id)
                        }
                        .buttonStyle(.plain)
                        .draggable(CaseReference(card.id))
                        .contextMenu {
                            MoveMenu(card: card)
                            Divider()
                            Button("管理の対象にしない") { Task { await store.setExcluded(true, card.id) } }
                        }
                    }
                }
            }
        }
        .padding(12).frame(width: 250)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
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
