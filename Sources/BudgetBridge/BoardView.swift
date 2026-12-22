import BudgetBridgeCore
import SwiftUI

/// 段階ごとのカンバン。完了と見送りは畳んでおく
struct BoardView: View {
    let board: Board
    @Binding var selectedCase: FolderPath?
    @State private var opened: Set<Board.Column.ID> = []

    var body: some View {
        if board.columns.isEmpty {
            ContentUnavailableView(
                "段階のフォルダが見つかりません", systemImage: "rectangle.split.3x1",
                description: Text("予算のフォルダの中に「10_検討中」「20_発注済」「80_完了」のようなフォルダを作ると、ここに並びます。"))
        } else {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(board.columns) { column in
                        if isFolded(column) {
                            FoldedColumn(column: column) { opened.insert(column.id) }
                        } else {
                            ColumnView(
                                column: column, selectedCase: $selectedCase,
                                fold: canFold(column) ? { opened.remove(column.id) } : nil)
                        }
                    }
                }
                .padding(16)
            }
        }
    }

    private func canFold(_ column: Board.Column) -> Bool { [.completed, .dismissed].contains(column.phase) }
    private func isFolded(_ column: Board.Column) -> Bool { canFold(column) && !opened.contains(column.id) }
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
    let column: Board.Column
    @Binding var selectedCase: FolderPath?
    /// 畳めない列では `nil`
    let fold: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(column.name).font(.headline)
                Text("\(column.cards.count)").foregroundStyle(.secondary)
                Spacer()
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
                if let date = name.date { Text(date.text).foregroundStyle(.secondary).monospacedDigit() }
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
