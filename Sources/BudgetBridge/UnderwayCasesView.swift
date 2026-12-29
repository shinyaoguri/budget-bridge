import BudgetBridgeCore
import SwiftUI

/// 手続きの途中の案件。長くかかっているものから並べ、押すとその案件を開く
struct UnderwayCasesView: View {
    @Environment(\.amounts) private var amounts
    let cases: [UnderwayCase]
    let today: CalendarDate
    let open: (LocatedCase) -> Void
    @State private var showsAll = false

    /// 初めから出す件数。下の予算が、開いたときから見えるようにする
    private static let shortCount = 5

    var body: some View {
        SummaryCard(
            title: "手続きの途中", symbol: "clock.fill", color: AnyShapeStyle(.orange),
            detail: cases.isEmpty ? nil : "日付からの日数"
        ) {
            if cases.isEmpty {
                Text("手続きの途中の案件はありません").foregroundStyle(.secondary)
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(cases.count)").font(.system(.largeTitle, design: .rounded).weight(.semibold))
                        .monospacedDigit()
                    Text("件").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    Text(total).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        .padding(.leading, 10)
                }
                .accessibilityElement(children: .combine)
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
            }
        }
    }

    private var total: String {
        let subtotal = CaseTotal(of: cases.map(\.card.item))
        return ["合計 \(subtotal.text(amounts))", subtotal.uncountedNote].compactMap(\.self).joined(
            separator: "・")
    }
}

private struct UnderwayRow: View {
    @Environment(\.amounts) private var amounts
    let item: UnderwayCase
    let today: CalendarDate

    var body: some View {
        HStack(spacing: 14) {
            Text(item.elapsedText(on: today))
                .font(.system(.body, design: .rounded).weight(.semibold)).monospacedDigit()
                .foregroundStyle(item.name.date == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                .frame(width: 68, alignment: .leading)
                .help(item.name.date?.text ?? "")
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name.title.isEmpty ? "件名なし" : amounts.hiding(in: item.name.title)).lineLimit(2)
                HStack(spacing: 4) {
                    BudgetDot(budget: item.card.budgetPath)
                    Text(amounts.hiding(in: item.card.place)).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(item.stageText).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                .frame(maxWidth: 240, alignment: .leading)
            Group {
                if let amount = item.card.item.countableAmount {
                    YenFigure(yen: amount.yen, size: .body, isApproximate: amount.isApproximate)
                } else {
                    Text("金額が未定").font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(width: 110, alignment: .trailing)
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.vertical, 9).contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}
