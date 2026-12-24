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
            VStack(alignment: .leading, spacing: 16) {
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

struct SummarySection<Content: View>: View {
    let title: String
    let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
            content
        }
        .summaryCard()
    }
}

extension View {
    fileprivate func summaryCard() -> some View {
        padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}

private struct PeriodSummary: View {
    let period: PeriodGroup
    let today: CalendarDate
    let balance: (Budget) -> Balance?
    let open: (Budget) -> Void
    @Binding var isExpanded: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button {
                isExpanded.toggle()
            } label: {
                header.contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isExpanded ? "開いています" : "畳んでいます")
            if isExpanded { details }
        }
        .summaryCard()
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                .font(.callout).foregroundStyle(.secondary).frame(width: 14).accessibilityHidden(true)
            Text(period.displayName).font(.title2.weight(.semibold))
            Spacer()
            if isExpanded {
                if let text = period.fiscalYear?.remainingText(on: today) {
                    Text(text).foregroundStyle(.secondary).monospacedDigit()
                }
            } else {
                Text("予算 \(period.budgets.count) 件").foregroundStyle(.secondary).monospacedDigit()
                if let total = period.total { RemainingText(balance: total, prefix: "残り ") }
            }
        }
    }

    @ViewBuilder private var details: some View {
        let balances = period.budgets.compactMap(balance)
        let elapsed = period.fiscalYear?.elapsedRatio(on: today)
        ForEach(period.summaryNotes, id: \.self) { note in
            Text(note).font(.callout).foregroundStyle(.orange)
        }
        VStack(spacing: 2) {
            if !balances.isEmpty {
                BudgetColumns {
                    EmptyView()
                } bar: {
                    EmptyView()
                } remaining: {
                    Text("残り")
                } considering: {
                    Text("検討中も買うと")
                }
                .font(.caption).foregroundStyle(.secondary)
                .accessibilityHidden(true)
            }
            ForEach(period.budgets, id: \.path) { budget in
                Button {
                    open(budget)
                } label: {
                    BudgetSummaryRow(name: budget.name, balance: balance(budget), elapsed: elapsed)
                        .padding(.vertical, 5).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityHint("この予算の案件を開く")
            }
            if balances.count > 1, let total = period.total {
                Divider()
                BudgetSummaryRow(name: "合計", balance: total, elapsed: elapsed, opens: false)
                    .padding(.vertical, 5)
            }
        }
        if !balances.isEmpty {
            BudgetBarLegend(balances: balances, elapsed: elapsed)
            let spending = period.labelSpending
            if !spending.rows.isEmpty {
                Divider()
                LabelSpendingView(spending: spending, deducted: period.total?.deducted ?? 0)
            }
        }
    }
}

/// 予算の行と、その上の見出しで、列の位置を揃える
private struct BudgetColumns<Name: View, Bar: View, Remaining: View, Considering: View>: View {
    var opens = false
    @ViewBuilder let name: Name
    @ViewBuilder let bar: Bar
    @ViewBuilder let remaining: Remaining
    @ViewBuilder let considering: Considering

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) { name }.frame(width: 180, alignment: .leading)
            ZStack { bar }.frame(maxWidth: .infinity)
            HStack { remaining }.lineLimit(1).frame(width: 120, alignment: .trailing)
            HStack { considering }.lineLimit(1).frame(width: 110, alignment: .trailing)
            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                .opacity(opens ? 1 : 0).accessibilityHidden(true)
        }
    }
}

private struct BudgetSummaryRow: View {
    let name: String
    /// 金額が無ければ `nil`
    let balance: Balance?
    let elapsed: Double?
    var opens = true

    var body: some View {
        Group {
            if let balance {
                BudgetColumns(opens: opens) {
                    Text(name).lineLimit(2)
                    Text(
                        [balance.budget.yenText, balance.usedText].compactMap(\.self).joined(separator: " の ")
                    )
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                } bar: {
                    BudgetBar(balance: balance, elapsed: elapsed).frame(height: 14)
                } remaining: {
                    RemainingText(balance: balance)
                } considering: {
                    Text(balance.remainingAfterConsidering.yenText).monospacedDigit()
                        .foregroundStyle(balance.remainingAfterConsidering < 0 ? .red : .secondary)
                        .accessibilityLabel(
                            "検討中も買うと \(balance.remainingAfterConsidering.yenText)")
                }
            } else {
                HStack(spacing: 12) {
                    Text(name).lineLimit(2).frame(width: 180, alignment: .leading)
                    Text("金額が無いので、残額は計算しません").font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
                }
            }
        }
        .help(balance?.breakdown ?? "")
        .accessibilityElement(children: .combine)
    }
}

/// 残り。超過か不完全なら印を付ける
private struct RemainingText: View {
    let balance: Balance
    var prefix = ""

    var body: some View {
        HStack(spacing: 4) {
            if balance.remaining < 0 || balance.isIncomplete {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(balance.remaining < 0 ? .red : .orange)
                    .accessibilityLabel(balance.remaining < 0 ? "超過" : "不完全")
            }
            Text(prefix + balance.remaining.yenText).monospacedDigit()
                .foregroundStyle(balance.remaining < 0 ? .red : .primary)
                .accessibilityLabel("残り \(balance.remaining.yenText)")
        }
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

    static let usedStyle = AnyShapeStyle(.tint)
    static let consideringStyle = AnyShapeStyle(.tint.opacity(0.4))
    static let remainingStyle = AnyShapeStyle(.quaternary)
    static let overStyle = AnyShapeStyle(.red)

    var body: some View {
        let lengths = Lengths(balance, elapsed: elapsed)
        GeometryReader { space in
            HStack(spacing: 0) {
                segment(lengths.used, Self.usedStyle, in: space.size.width)
                segment(lengths.considering, Self.consideringStyle, in: space.size.width)
                segment(lengths.remaining, Self.remainingStyle, in: space.size.width)
                segment(lengths.over, Self.overStyle, in: space.size.width)
            }
            .clipShape(.rect(cornerRadius: 3))
            if let elapsed = lengths.elapsed {
                Rectangle().fill(.primary).frame(width: 2, height: space.size.height + 8)
                    .offset(x: elapsed * space.size.width - 1, y: -4)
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
            item("引いた額", BudgetBar.usedStyle)
            if balances.contains(where: { $0.considering > 0 }) { item("検討中", BudgetBar.consideringStyle) }
            item("残り", BudgetBar.remainingStyle)
            if balances.contains(where: { $0.remaining < 0 }) { item("予算を超えた額", BudgetBar.overStyle) }
            if let elapsed {
                HStack(spacing: 5) {
                    Rectangle().fill(.primary).frame(width: 2, height: 12)
                    Text("今日 (年度の \(Int((elapsed * 100).rounded(.down)))%)").monospacedDigit()
                }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func item(_ name: String, _ style: AnyShapeStyle) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(style).frame(width: 10, height: 10)
            Text(name)
        }
    }
}

/// 引いた額を、ラベルごとに比べる
private struct LabelSpendingView: View {
    let spending: LabelSpending
    /// 引いた額の合計
    let deducted: Int

    var body: some View {
        let longest = max(spending.rows.map(\.yen).max() ?? 0, 1)
        VStack(alignment: .leading, spacing: 8) {
            Text("何に使ったか").font(.headline).accessibilityAddTraits(.isHeader)
            ForEach(spending.rows, id: \.label) { row in
                HStack(spacing: 12) {
                    Text(row.label.map { "#\($0)" } ?? "ラベルなし").lineLimit(1)
                        .foregroundStyle(row.label == nil ? .secondary : .primary)
                        .frame(width: 180, alignment: .leading)
                    GeometryReader { space in
                        RoundedRectangle(cornerRadius: 3)
                            .fill(row.label == nil ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.tint))
                            .frame(width: Double(row.yen) / Double(longest) * space.size.width)
                    }
                    .frame(height: 10).accessibilityHidden(true)
                    Text(row.yen.yenText).monospacedDigit().lineLimit(1)
                        .frame(width: 120, alignment: .trailing)
                    Text(share(of: row)).foregroundStyle(.secondary).monospacedDigit()
                        .frame(width: 44, alignment: .trailing)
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
