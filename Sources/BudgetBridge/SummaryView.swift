import BudgetBridgeCore
import SwiftUI

/// すべての予算のサマリー。左の一覧では分からない、止まっている手続き、年度末までに使い切れるか、
/// 何に使ったかを出す (docs/decisions/0101)。
///
/// 年度の違う予算を足しても使える額にならないので、まとまりをまたいだ総計は出さない。
struct SummaryView: View {
    let ledger: Ledger
    let today: CalendarDate
    /// この予算のカンバンへ移る
    let openBudget: (Budget) -> Void
    /// この案件の詳細を開く
    let openCase: (Board.Card) -> Void
    /// 初めの状態から、開くか畳むかを変えたまとまり
    @State private var toggled: Set<FolderPath> = []

    var body: some View {
        let periods = ledger.periodGroups
        let opened = Self.initiallyOpen(periods, on: today)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                UnderwayCasesView(cases: ledger.underway, today: today, open: openCase)
                // 名前の順に並ぶので、最後がいちばん新しい
                ForEach(periods.reversed(), id: \.path) { period in
                    PeriodSummary(
                        period: period, today: today, balance: ledger.balance(of:), open: openBudget,
                        isExpanded: Binding {
                            opened.contains(period.path) != toggled.contains(period.path)
                        } set: { isExpanded in
                            if isExpanded == opened.contains(period.path) {
                                toggled.remove(period.path)
                            } else {
                                toggled.insert(period.path)
                            }
                        })
                }
            }
            .frame(maxWidth: 960, alignment: .leading)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background { SummaryBackground() }
    }

    /// 初めから開いておくまとまり。終わった年度は畳むが、すべて終わっていれば、いちばん新しいものを開く
    static func initiallyOpen(_ periods: [PeriodGroup], on today: CalendarDate) -> Set<FolderPath> {
        let current = periods.filter { $0.fiscalYear?.isOver(on: today) != true }
        return Set((current.isEmpty ? periods.suffix(1) : current).map(\.path))
    }
}

extension PeriodGroup {
    fileprivate var fiscalYear: FiscalYear? { path.name.flatMap(FiscalYear.init(periodName:)) }
}

/// 1 つのまとまり。見出しの下に、残りと使いみちのカードを並べる
private struct PeriodSummary: View {
    let period: PeriodGroup
    let today: CalendarDate
    let balance: (Budget) -> Balance?
    let open: (Budget) -> Void
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                isExpanded.toggle()
            } label: {
                header.contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isExpanded ? "開いています" : "畳んでいます")
            if isExpanded {
                RemainingCard(
                    period: period, balance: balance, elapsed: period.fiscalYear?.elapsedRatio(on: today),
                    detail: period.fiscalYear?.remainingText(on: today), open: open)
                let spending = period.labelSpending
                if !spending.rows.isEmpty {
                    LabelSpendingCard(spending: spending, deducted: period.total?.deducted ?? 0)
                }
            }
        }
        .padding(.top, 8)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(period.displayName).font(.title2.bold())
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.callout.weight(.semibold)).foregroundStyle(.secondary).accessibilityHidden(true)
            Spacer()
            if !isExpanded, let total = period.total {
                Text("残り").foregroundStyle(.secondary)
                YenFigure(yen: total.remaining)
            }
        }
        .padding(.horizontal, 4)
    }
}

/// まとまりの残りの合計と、予算ごとの使い方
private struct RemainingCard: View {
    let period: PeriodGroup
    let balance: (Budget) -> Balance?
    let elapsed: Double?
    let detail: String?
    let open: (Budget) -> Void

    var body: some View {
        let balances = period.budgets.compactMap(balance)
        SummaryCard(title: "残り", symbol: "yensign.circle.fill", color: AnyShapeStyle(.tint), detail: detail) {
            if let total = period.total {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    YenFigure(yen: total.remaining, size: .largeTitle)
                    if total.considering > 0 { AfterConsidering(balance: total) }
                }
            }
            ForEach(period.summaryNotes, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(.orange)
            }
            VStack(spacing: 0) {
                ForEach(period.budgets, id: \.path) { budget in
                    Divider()
                    Button {
                        open(budget)
                    } label: {
                        BudgetSummaryRow(name: budget.name, balance: balance(budget), elapsed: elapsed)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("この予算の案件を開く")
                }
            }
            if !balances.isEmpty { BudgetBarLegend(balances: balances, elapsed: elapsed) }
        }
    }
}

/// 検討中のものもすべて買ったときの残り
private struct AfterConsidering: View {
    let balance: Balance

    var body: some View {
        let yen = balance.remainingAfterConsidering
        Text("検討中も買うと \(yen.yenText)").font(.callout).monospacedDigit().lineLimit(1)
            .foregroundStyle(yen < 0 ? .red : .secondary)
    }
}

private struct BudgetSummaryRow: View {
    let name: String
    /// 金額が無ければ `nil`
    let balance: Balance?
    let elapsed: Double?

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(name).fontWeight(.medium).lineLimit(2)
                    Spacer()
                    if let balance {
                        if balance.remaining < 0 || balance.isIncomplete {
                            Image(systemName: "exclamationmark.triangle.fill").font(.callout)
                                .foregroundStyle(balance.remaining < 0 ? .red : .orange)
                                .accessibilityLabel(balance.remaining < 0 ? "超過" : "不完全")
                        }
                        Text("残り").font(.caption).foregroundStyle(.secondary)
                        YenFigure(yen: balance.remaining)
                    }
                }
                if let balance {
                    BudgetBar(balance: balance, elapsed: elapsed).frame(height: 12)
                    HStack {
                        Text(
                            [balance.budget.yenText, balance.usedText].compactMap(\.self)
                                .joined(separator: " の ")
                        )
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        Spacer()
                        if balance.considering > 0 { AfterConsidering(balance: balance) }
                    }
                } else {
                    Text("金額が無いので、残額は計算しません").font(.callout).foregroundStyle(.secondary)
                }
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.vertical, 11).contentShape(.rect)
        .help(balance?.breakdown ?? "")
        .accessibilityElement(children: .combine)
    }
}

/// 予算の使い方を割合で表す横棒。予算の大きさによらず、棒の長さは同じにする
struct BudgetBar: View {
    /// 棒の全体を 1 としたときの、それぞれの長さ
    struct Lengths: Equatable {
        /// 予算の中で引いた額
        let used: Double
        /// 検討中の額のうち、予算に収まる分
        let considering: Double
        /// 検討中のものも買った後の残り
        let remaining: Double
        /// 予算を超えて引いた額
        let over: Double
        /// 年度の経過を示す線の位置。超えていれば、予算の分の中で測る
        let elapsed: Double?

        init(_ balance: Balance, elapsed ratio: Double?) {
            let scale = max(balance.budget, balance.deducted)
            let length = { (yen: Int) in scale > 0 ? Double(max(yen, 0)) / Double(scale) : 0 }
            used = length(min(balance.deducted, balance.budget))
            considering = length(min(balance.considering, balance.remaining))
            remaining = length(balance.remainingAfterConsidering)
            over = length(-balance.remaining)
            elapsed = balance.budget > 0 ? ratio.map { $0 * length(balance.budget) } : nil
        }
    }

    let balance: Balance
    /// 年度のうち過ぎた割合。分からなければ `nil`
    let elapsed: Double?

    var body: some View {
        let lengths = Lengths(balance, elapsed: elapsed)
        GeometryReader { space in
            HStack(spacing: 1.5) {
                segment(lengths.used, ChartStyle.used, in: space.size.width)
                segment(lengths.considering, ChartStyle.considering, in: space.size.width)
                segment(lengths.remaining, ChartStyle.remaining, in: space.size.width)
                segment(lengths.over, ChartStyle.over, in: space.size.width)
            }
            // 区切りの隙間の分だけ、右へはみ出さないようにする
            .frame(width: space.size.width, alignment: .leading)
            .clipShape(.capsule)
            if let elapsed = lengths.elapsed {
                Capsule().fill(.primary).frame(width: 2.5, height: space.size.height + 8)
                    .offset(x: elapsed * space.size.width - 1.25, y: -4)
            }
        }
        // 金額は隣に文字で出している
        .accessibilityHidden(true)
    }

    @ViewBuilder private func segment(_ length: Double, _ style: AnyShapeStyle, in width: Double) -> some View
    {
        if length > 0 { Rectangle().fill(style).frame(width: length * width) }
    }
}

private struct BudgetBarLegend: View {
    let balances: [Balance]
    let elapsed: Double?

    var body: some View {
        HStack(spacing: 14) {
            item("引いた額", ChartStyle.used)
            if balances.contains(where: { $0.considering > 0 }) { item("検討中", ChartStyle.considering) }
            item("残り", ChartStyle.remaining)
            if balances.contains(where: { $0.remaining < 0 }) { item("予算を超えた額", ChartStyle.over) }
            if let elapsed {
                HStack(spacing: 5) {
                    Capsule().fill(.primary).frame(width: 2.5, height: 12)
                    Text("今日 (年度の \(Int((elapsed * 100).rounded(.down)))%)").monospacedDigit()
                }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func item(_ name: String, _ style: AnyShapeStyle) -> some View {
        HStack(spacing: 5) {
            Circle().fill(style).frame(width: 9, height: 9)
            Text(name)
        }
    }
}

/// 引いた額を、ラベルごとに比べる
private struct LabelSpendingCard: View {
    let spending: LabelSpending
    /// 引いた額の合計
    let deducted: Int

    var body: some View {
        let longest = max(spending.rows.map(\.yen).max() ?? 0, 1)
        SummaryCard(
            title: "何に使ったか", symbol: "tag.fill", color: AnyShapeStyle(.purple),
            detail: "引いた額 \(deducted.yenText)"
        ) {
            ForEach(spending.rows, id: \.label) { row in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(row.label ?? "ラベルなし").fontWeight(.medium).lineLimit(1)
                            .foregroundStyle(row.label == nil ? .secondary : .primary)
                        Spacer()
                        Text(share(of: row)).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                        YenFigure(yen: row.yen)
                    }
                    GeometryReader { space in
                        Capsule()
                            .fill(
                                row.label == nil ? AnyShapeStyle(.gray.opacity(0.4)) : AnyShapeStyle(.purple)
                            )
                            // 額が小さくても、丸い端がつぶれない長さにする
                            .frame(
                                width: max(
                                    Double(row.yen) / Double(longest) * space.size.width, space.size.height))
                    }
                    .frame(height: 12).accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
            if spending.hasOverlap {
                Text("ラベルが 2 つ以上の案件は、それぞれに足しています。合計は、引いた額より大きくなります。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func share(of row: LabelSpending.Row) -> String {
        deducted > 0 ? "\(Int((Double(row.yen) / Double(deducted) * 100).rounded()))%" : ""
    }
}
