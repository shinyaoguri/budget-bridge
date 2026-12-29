import AppKit
import BudgetBridgeCore
import SwiftUI

/// 1 つの予算の、段階ごとのカンバン。どの列も畳める
struct BoardView: View {
    @Environment(LedgerStore.self) private var store
    let board: Board
    @Binding var selectedCase: FolderPath?
    /// この列に新しい案件を作る
    let create: (StageName) -> Void
    /// 書類を入れた新しい案件を、この列に作る
    let importDocuments: ([URL], StageName) -> Void
    /// 案件を、別の案件のカードに重ねて落とした。扱わなければ `false` を返し、その列へ移す
    let dropOnCard: ([FolderPath], LocatedCase) -> Bool

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 10) {
                ForEach(board.columns) { column in
                    if isFolded(column) {
                        FoldedColumn(column: column) { store.preferences.setFolded(false, column: column.id) }
                            .dropTarget {
                                move($0, to: column)
                            } importDocuments: {
                                importDocuments($0, column.id)
                            }
                    } else {
                        ColumnView(
                            column: column, selectedCase: $selectedCase, shownCase: shownCase,
                            move: { move($0, to: column) },
                            dropOnCard: dropOnCard,
                            create: { create(column.id) },
                            fold: { fold(column) }
                        )
                        .dropTarget {
                            move($0, to: column)
                        } importDocuments: {
                            importDocuments($0, column.id)
                        }
                    }
                }
            }
            .padding(.horizontal, Look.margin).padding(.top, 8).padding(.bottom, Look.margin)
            // 畳んだ列だけになると高さが縮み、上の残額ごと画面の中ほどへ寄せられる
            .frame(maxHeight: .infinity, alignment: .top)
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
        store.preferences.setFolded(true, column: column.id)
        // 見えないものを、選んだままにしない
        store.selection.remove(column.cards.map(\.id))
    }

    private func isFolded(_ column: Board.Column) -> Bool {
        store.preferences.foldedColumns.contains(column.id)
    }
}

/// 予算が 1 つも無いときの案内
struct EmptyBoardView: View {
    let hasUnread: Bool
    var createBudget: () -> Void = {}

    var title: String { hasUnread ? "まだ取得できていないフォルダがあります" : "段階のフォルダが見つかりません" }

    var explanation: String {
        hasUnread
            ? "取得が終わると、ここに段階が並びます。上の「未取得」を押すと、どのフォルダかが分かります。"
            : "予算を作ると、\(Self.stageFolders)の段階のフォルダもでき、ここに並びます。Finder で作ったものも読めます。"
    }

    /// 予算を作ると最初にできるフォルダ。`「10_(未整理)」「20_(検討中)」` の形
    static var stageFolders: String {
        let stages = NewBudget.standardStages.map {
            (name: $0.name, branch: Character?.none, deducts: $0.deducts)
        }
        return (Stage.folderNames(for: stages) ?? []).map { "「\($0)」" }.joined()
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
    @Environment(\.amounts) private var amounts
    let column: Board.Column
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(spacing: 6) {
                Image(systemName: "chevron.right")
                StageLabel(name: column.name, branch: column.branch).font(.headline)
                Text("\(column.cards.count) 件").foregroundStyle(.secondary)
                SubtotalView(subtotal: column.subtotal)
            }
            .padding(12).frame(minWidth: 90)
            .background(Look.well, in: .rect(cornerRadius: Look.panelRadius))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(column.name) \(column.cards.count) 件を開く。\(column.subtotal.spoken(amounts))")
    }
}

/// 列の案件の合計と、足していない件数
private struct SubtotalView: View {
    @Environment(\.amounts) private var amounts
    let subtotal: CaseTotal

    var body: some View {
        // 隣の列とカードの上端が揃うように、断りを次の行へ送らない
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(subtotal.text(amounts)).font(.callout).monospacedDigit().foregroundStyle(.secondary)
            if let note = subtotal.uncountedNote {
                Text(note).font(.caption).foregroundStyle(.orange)
                    .help("金額が無いか、確認が必要な案件は、小計に足していません")
            }
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(subtotal.spoken(amounts))
    }
}

private struct ColumnView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.amounts) private var amounts
    let column: Board.Column
    @Binding var selectedCase: FolderPath?
    /// 詳細を開いていて、カードも見えている案件
    let shownCase: FolderPath?
    /// 案件をこの列へ移す
    let move: ([FolderPath]) -> Void
    let dropOnCard: ([FolderPath], LocatedCase) -> Bool
    let create: () -> Void
    let fold: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                header
                SubtotalView(subtotal: column.subtotal)
            }
            .padding(.horizontal, 10).padding(.top, 4)
            ScrollView {
                LazyVStack(spacing: 8) {
                    ForEach(column.cards) { card in
                        cardButton(card)
                    }
                }
                // カードの影が、端で切れないようにする
                .padding(.bottom, 2)
            }
        }
        .padding(Look.panelPadding).frame(width: 250)
        .background(Look.well, in: .rect(cornerRadius: Look.panelRadius))
    }

    private var header: some View {
        HStack {
            StageLabel(name: column.name, branch: column.branch).font(.headline).lineLimit(1)
            Text("\(column.cards.count)").foregroundStyle(.secondary).monospacedDigit()
            Spacer()
            Group {
                Button("\(column.name)に新しい案件を作る", systemImage: "plus", action: create)
                    .help("この段階に新しい案件を作る")
                Button("\(column.name)を畳む", systemImage: "chevron.left", action: fold)
                    .help("この列を畳む")
            }
            .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
        }
    }

    private func cardButton(_ card: LocatedCase) -> some View {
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
            // 表示のたびに作られるので、すべての案件から数え直さない
            DragPreview(card: card, count: isPicked(card) ? store.selection.items.count : 1)
                // ドラッグ中の絵は別の所で描かれるので、今の設定を渡す
                .environment(\.amounts, amounts)
        }
        .contextMenu { menu(for: card) }
        // いくつか選んで運ぶときは、列へ移すことになる
        .dropTarget(cornerRadius: Look.cardRadius, isInside: store.selection.items.count > 1) { items in
            if !dropOnCard(items, card) { move(items) }
        } importDocuments: { documents in
            // Finder から落とした後、そのまま内容を直せるようにする
            NSApp.activate()
            Task { await store.addDocuments(documents, to: card.id) }
        }
    }
}

extension ColumnView {
    /// ⌘ で 1 件ずつ、⇧ で範囲を選ぶ。どちらも、開いている詳細には触れない
    private func click(_ card: LocatedCase) {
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

    private func isSelected(_ card: LocatedCase) -> Bool {
        store.selection.isEmpty ? selectedCase == card.id : isPicked(card)
    }

    private func isPicked(_ card: LocatedCase) -> Bool { store.selection.items.contains(card.id) }

    /// 選んだものをドラッグしたら、選んだもの全部を運ぶ
    private func dragged(with card: LocatedCase) -> [FolderPath] {
        guard isPicked(card) else { return [card.id] }
        return (store.ledger?.cards ?? []).map(\.id).filter { store.selection.items.contains($0) }
    }

    @ViewBuilder private func menu(for card: LocatedCase) -> some View {
        let items = store.selection.items
        if items.count > 1, items.contains(card.id) {
            Section("選んだ \(items.count) 件") { MoveManyMenu(items: items) }
        } else {
            MoveMenu(card: card)
            Divider()
            PrintCaseButton(item: card.id).labelStyle(.titleOnly)
            MergeCaseButton(card: card)
            Button("対象外にする") { Task { await store.setExcluded(true, card.id) } }
        }
    }
}

private struct DragPreview: View {
    let card: LocatedCase
    let count: Int

    var body: some View {
        CardView(card: card, isSelected: true).frame(width: 234)
            .overlay(alignment: .topTrailing) {
                if count > 1 {
                    Text("\(count)").font(.callout.bold()).foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2).background(.red, in: .capsule)
                }
            }
    }
}

private struct CardView: View {
    @Environment(\.amounts) private var amounts
    let card: LocatedCase
    let isSelected: Bool

    private var name: CaseName { card.item.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name.title.isEmpty ? "件名なし" : amounts.hiding(in: name.title)).lineLimit(3)
            HStack {
                if let amount = name.amount {
                    Text(amounts.text(amount.yen, isApproximate: amount.isApproximate))
                        .fontWeight(.medium).monospacedDigit()
                } else {
                    Text("金額なし").foregroundStyle(.secondary)
                }
                Spacer()
                if let date = name.date {
                    Text(date.text).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            .font(.callout)
            if card.item.flow != nil || !name.labels.isEmpty {
                HStack(spacing: 4) {
                    if let flow = card.item.flow { Text(flow) }
                    ForEach(name.labels, id: \.self) { label in
                        Text(label).padding(.horizontal, 7).padding(.vertical, 2)
                            .background(Look.well, in: .capsule)
                            .accessibilityLabel("ラベル \(label)")
                    }
                }
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if !card.item.issues.isEmpty {
                Label("確認が必要", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundStyle(.orange)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .raisedCard(radius: Look.cardRadius, isSelected: isSelected)
        .contentShape(.rect)
    }
}
