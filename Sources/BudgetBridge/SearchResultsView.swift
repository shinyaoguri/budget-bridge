import BudgetBridgeCore
import SwiftUI

/// すべての予算から見つけた取引。選ぶと、一覧を残したまま詳細を開く
struct SearchResultsView: View {
    @Environment(LedgerStore.self) private var store
    let results: [FoundCase]
    let ledger: Ledger
    @Binding var selectedCase: FolderPath?
    let showOnBoard: (LocatedCase) -> Void

    var body: some View {
        VStack(spacing: 0) {
            SearchStatusBar(count: results.count, unreadFolders: ledger.unread.count)
            Divider()
            if !results.isEmpty {
                list
            } else if store.search.hasReadMemos {
                ContentUnavailableView {
                    Label("取引が見つかりません", systemImage: "magnifyingglass")
                } description: {
                    Text("件名・ラベル・段階・予算・金額・日付と、メモから探します。空白で区切ると、すべてを含む取引だけになります")
                }
                .frame(maxHeight: .infinity)
            } else {
                ProgressView("メモを探しています").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // 検索を始めたときと、フォルダを読み直すたびに読む
        .task(id: store.lastRead) { await store.readMemosForSearch() }
    }

    private var list: some View {
        List(results, selection: $selectedCase) { found in
            FoundCaseRow(found: found) { showOnBoard(found.card) }
        }
        .contextMenu(forSelectionType: FolderPath.self) { items in
            if let found = found(items) {
                Button("カンバンで表示") { showOnBoard(found.card) }
                Button("Finder で開く") { store.openFolder(of: found.id) }
            }
        } primaryAction: { items in
            if let found = found(items) { showOnBoard(found.card) }
        }
    }

    private func found(_ items: Set<FolderPath>) -> FoundCase? {
        results.first { items.contains($0.id) }
    }
}

/// 見つかった件数と、探せていないもの
private struct SearchStatusBar: View {
    @Environment(LedgerStore.self) private var store
    let count: Int
    let unreadFolders: Int

    var body: some View {
        let unreadMemos = store.search.index?.unreadMemos.count ?? 0
        VStack(alignment: .leading, spacing: 6) {
            Text("\(count) 件").font(.headline).monospacedDigit()
            if let gap = SearchGap.folders(unreadFolders) { gapLabel(gap) }
            if let gap = SearchGap.memos(unreadMemos) {
                HStack(spacing: 8) {
                    gapLabel(gap)
                    if store.search.isFetching {
                        ProgressView().controlSize(.small)
                        Text("ダウンロードしています…").foregroundStyle(.secondary)
                    } else {
                        Button("ダウンロードして探す") { Task { await store.fetchMemosForSearch() } }
                            .buttonStyle(.link)
                    }
                }
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .barPadding()
    }

    private func gapLabel(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
    }
}

private struct FoundCaseRow: View {
    @Environment(\.amounts) private var amounts
    let found: FoundCase
    let showOnBoard: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(found.name.date?.text ?? "日付なし").font(.callout).monospacedDigit()
                .foregroundStyle(.secondary).frame(width: 84, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                Text(found.name.title.isEmpty ? "件名なし" : amounts.hiding(in: found.name.title)).lineLimit(2)
                HStack(spacing: 4) {
                    BudgetDot(budget: found.card.budgetPath)
                    Text(
                        ([amounts.hiding(in: found.card.place)] + found.name.labels.map { "#\($0)" }).joined(
                            separator: "  ")
                    )
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                ForEach(found.memoLines.map { amounts.hiding(in: $0) }, id: \.self) { line in
                    Label(line, systemImage: "note.text").font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).accessibilityLabel("メモ: \(line)")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(found.stageText).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                .frame(maxWidth: 160, alignment: .leading)
            Text(found.amountText(amounts)).monospacedDigit()
                .foregroundStyle(found.name.amount == nil ? .secondary : .primary)
                .frame(width: 100, alignment: .trailing)
            Button("カンバンで表示", systemImage: "arrow.right.circle", action: showOnBoard)
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .help("この取引のある予算のカンバンへ移る")
        }
        .padding(.vertical, 5)
    }
}
