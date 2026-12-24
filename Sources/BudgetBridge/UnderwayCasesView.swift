import BudgetBridgeCore
import SwiftUI

/// 手続きの途中の案件。長くかかっているものから並べ、押すとその案件を開く
struct UnderwayCasesView: View {
    let cases: [UnderwayCase]
    let today: CalendarDate
    let open: (Board.Card) -> Void
    @State private var showsAll = false

    /// 初めから出す件数。下の予算が、開いたときから見えるようにする
    private static let shortCount = 5

    var body: some View {
        SummarySection("手続きの途中") {
            if cases.isEmpty {
                Text("手続きの途中の案件はありません").foregroundStyle(.secondary)
            } else {
                Text(total).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                VStack(spacing: 0) {
                    ForEach(showsAll ? cases : Array(cases.prefix(Self.shortCount))) { item in
                        Divider()
                        Button {
                            open(item.card)
                        } label: {
                            UnderwayRow(item: item, today: today)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("この案件を開く")
                    }
                }
                if cases.count > Self.shortCount {
                    Button(
                        showsAll ? "古い \(Self.shortCount) 件だけを表示" : "ほか \(cases.count - Self.shortCount) 件を表示"
                    ) {
                        showsAll.toggle()
                    }
                    .buttonStyle(.link)
                }
                Text("日数は、案件の名前にある日付から数えています。").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var total: String {
        let subtotal = Board.Subtotal(of: cases.map(\.card.item))
        return ["\(cases.count) 件", "合計 \(subtotal.display)", subtotal.uncountedNote]
            .compactMap(\.self).joined(separator: "・")
    }
}

private struct UnderwayRow: View {
    let item: UnderwayCase
    let today: CalendarDate

    var body: some View {
        HStack(spacing: 12) {
            Text(item.elapsedText(on: today))
                .monospacedDigit().frame(width: 64, alignment: .trailing)
                .foregroundStyle(item.name.date == nil ? .secondary : .primary)
                .help(item.name.date?.text ?? "")
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name.title.isEmpty ? "件名なし" : item.name.title).lineLimit(2)
                Text(item.place).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(item.stageText).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                .frame(maxWidth: 220, alignment: .leading)
            Text(item.amountText).monospacedDigit().lineLimit(1).frame(width: 110, alignment: .trailing)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.vertical, 7).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
