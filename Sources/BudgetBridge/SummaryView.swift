import BudgetBridgeCore
import SwiftUI

/// すべての予算のサマリー。左の一覧では分からない、止まっている手続き、期限までに使い切れるか、
/// 何に使ったかを出す (docs/decisions/0101)。
///
/// 年度の違う予算を足しても使える額にならないので、まとまりをまたいだ総計は出さない。
struct SummaryView: View {
    let ledger: Ledger
    let today: CalendarDate
    /// この予算のカンバンへ移る
    let openBudget: (Budget) -> Void
    /// この案件の詳細を開く
    let openCase: (LocatedCase) -> Void
    /// 初めの状態から、開くか畳むかを変えたまとまり
    @State private var toggled: Set<FolderPath> = []

    var body: some View {
        let periods = ledger.periodGroups
        let opened = Self.initiallyOpen(ledger, on: today)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                UnderwayCasesView(cases: ledger.underway, today: today, open: openCase)
                // 名前の順に並ぶので、最後がいちばん新しい
                ForEach(periods.reversed(), id: \.path) { period in
                    PeriodSummary(
                        period: period, today: today, balance: ledger.balance(of:),
                        schedule: ledger.schedule(of:),
                        open: openBudget,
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
            .padding(Look.margin)
            .frame(maxWidth: .infinity)
        }
        .background(Look.well)
    }

    /// 初めから開いておくまとまり。中の予算がどれも終わっていれば畳むが、すべて畳むことになれば、いちばん新しいものを開く
    static func initiallyOpen(_ ledger: Ledger, on today: CalendarDate) -> Set<FolderPath> {
        let periods = ledger.periodGroups
        let current = periods.filter { period in
            !period.budgets.allSatisfy { ledger.schedule(of: $0).isOver(on: today) }
        }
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
    let schedule: (Budget) -> BudgetSchedule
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
                    period: period, today: today, balance: balance, schedule: schedule,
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
    @Environment(\.budgetColors) private var colors
    let period: PeriodGroup
    let today: CalendarDate
    let balance: (Budget) -> Balance?
    let schedule: (Budget) -> BudgetSchedule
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
                        BudgetSummaryRow(
                            name: budget.name, balance: balance(budget), schedule: schedule(budget),
                            today: today)
                    }
                    .buttonStyle(.plain)
                    .budgetTint(budget.path)
                    .accessibilityHint("この予算の案件を開く")
                }
            }
            if !balances.isEmpty {
                // 棒を出すのは、金額のある予算だけ
                BudgetBarLegend(
                    balances: balances,
                    schedules: period.budgets.filter { balance($0) != nil }.map(schedule), today: today
                )
                // 棒の色が予算ごとに違えば、どの予算の色でもない灰色で、濃さの違いだけを示す
                .tint(period.budgets.contains { colors[$0.path] != nil } ? Color.gray : nil)
            }
        }
    }
}

/// 検討中のものもすべて買ったときの残り
struct AfterConsidering: View {
    @Environment(\.amounts) private var amounts
    let balance: Balance

    var body: some View {
        let yen = balance.remainingAfterConsidering
        Text("検討中も買うと \(amounts.text(yen))").font(.callout).monospacedDigit().lineLimit(1)
            .foregroundStyle(yen < 0 ? .red : .secondary)
    }
}

private struct BudgetSummaryRow: View {
    @Environment(\.amounts) private var amounts
    let name: String
    /// 金額が無ければ `nil`
    let balance: Balance?
    let schedule: BudgetSchedule
    let today: CalendarDate

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(amounts.hiding(in: name)).fontWeight(.medium).lineLimit(2)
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
                    BudgetBar(balance: balance, schedule: schedule, today: today)
                        .frame(height: Look.barHeight)
                    HStack {
                        Text(balance.usageText(amounts))
                            .font(.callout).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                        Spacer()
                        if balance.considering > 0 { AfterConsidering(balance: balance) }
                    }
                } else {
                    Text("金額が無いので、残額は計算しません").font(.callout).foregroundStyle(.secondary)
                }
                if let text = schedule.nextText(on: today) {
                    Label(text, systemImage: "calendar")
                        .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
                ScheduleNotes(schedule: schedule)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.vertical, 11).contentShape(.rect)
        .help(balance?.breakdown(amounts) ?? "")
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
        /// 期間の経過を示す線の位置。超えていれば、予算の分の中で測る
        let elapsed: Double?
        /// ラベル付きの日付の位置。`elapsed` と同じ測り方にする
        let marks: [Double]

        init(_ balance: Balance, elapsed ratio: Double?, marks: [Double] = []) {
            let scale = max(balance.budget, balance.deducted)
            let length = { (yen: Int) in scale > 0 ? Double(max(yen, 0)) / Double(scale) : 0 }
            used = length(min(balance.deducted, balance.budget))
            considering = length(min(balance.considering, balance.remaining))
            remaining = length(balance.remainingAfterConsidering)
            over = length(-balance.remaining)
            let place = { (ratio: Double) in ratio * length(balance.budget) }
            elapsed = balance.budget > 0 ? ratio.map(place) : nil
            self.marks = balance.budget > 0 ? marks.map(place) : []
        }
    }

    @Environment(\.amounts) private var amounts
    @Environment(\.kindColors) private var kindColors
    let balance: Balance
    /// あれば、引いた額をこの割合で塗り分ける
    var kinds: KindSpending?
    let schedule: BudgetSchedule
    let today: CalendarDate

    var body: some View {
        let lengths = Lengths(
            balance, elapsed: schedule.elapsedRatio(on: today), marks: schedule.markRatios)
        GeometryReader { space in
            HStack(spacing: 1.5) {
                if let kinds, kinds.isDivisible {
                    ForEach(kinds.rows, id: \.group) { row in
                        segment(
                            lengths.used * (kinds.share(of: row) ?? 0),
                            ChartStyle.kind(row.group, in: kinds, colors: kindColors),
                            in: space.size.width
                        )
                        .help(kinds.text(of: row, amounts))
                    }
                } else {
                    segment(lengths.used, ChartStyle.used, in: space.size.width)
                }
                segment(lengths.considering, ChartStyle.considering, in: space.size.width)
                segment(lengths.remaining, ChartStyle.remaining, in: space.size.width)
                segment(lengths.over, ChartStyle.over, in: space.size.width)
            }
            // 区切りの隙間の分だけ、右へはみ出さないようにする
            .frame(width: space.size.width, alignment: .leading)
            .clipShape(.capsule)
            ForEach(Array(lengths.marks.enumerated()), id: \.offset) { _, mark in
                ScheduleMark().offset(
                    x: mark * space.size.width - ScheduleMark.size / 2,
                    y: (space.size.height - ScheduleMark.size) / 2)
            }
            if let elapsed = lengths.elapsed {
                Capsule().fill(.primary).frame(width: 2.5, height: space.size.height + 8)
                    .offset(x: elapsed * space.size.width - 1.25, y: -4)
            }
        }
        // 金額も日付も、隣に文字で出している
        .accessibilityHidden(true)
    }

    @ViewBuilder private func segment(_ length: Double, _ style: AnyShapeStyle, in width: Double) -> some View
    {
        if length > 0 { Rectangle().fill(style).frame(width: length * width) }
    }
}

/// 棒の中の、ラベル付きの日付の位置
private struct ScheduleMark: View {
    static let size: CGFloat = 6

    var body: some View {
        Circle().fill(Color(nsColor: .textBackgroundColor))
            .strokeBorder(.primary, lineWidth: 1.5)
            .frame(width: Self.size, height: Self.size)
    }
}

/// 期間と日付について、人に直してもらうこと
struct ScheduleNotes: View {
    let schedule: BudgetSchedule

    var body: some View {
        ForEach(schedule.notes, id: \.self) { note in
            Label(note, systemImage: "calendar.badge.exclamationmark")
                .font(.callout).foregroundStyle(.orange)
        }
    }
}

private struct BudgetBarLegend: View {
    let balances: [Balance]
    let schedules: [BudgetSchedule]
    let today: CalendarDate

    var body: some View {
        HStack(spacing: 14) {
            item("引いた額", ChartStyle.used)
            if balances.contains(where: { $0.considering > 0 }) { item("検討中", ChartStyle.considering) }
            item("残り", ChartStyle.remaining)
            if balances.contains(where: { $0.remaining < 0 }) { item("予算を超えた額", ChartStyle.over) }
            if schedules.contains(where: { $0.elapsedRatio(on: today) != nil }) {
                HStack(spacing: 5) {
                    Capsule().fill(.primary).frame(width: 2.5, height: 12)
                    Text("今日")
                }
            }
            if schedules.contains(where: { !$0.markRatios.isEmpty }) {
                HStack(spacing: 5) {
                    ScheduleMark()
                    Text("予定の日")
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
    @Environment(\.amounts) private var amounts
    let spending: LabelSpending
    /// 引いた額の合計
    let deducted: Int

    var body: some View {
        let longest = max(spending.rows.map(\.yen).max() ?? 0, 1)
        SummaryCard(
            title: "何に使ったか", symbol: "tag.fill", color: AnyShapeStyle(.purple),
            detail: "引いた額 \(amounts.text(deducted))"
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
                    .frame(height: Look.barHeight).accessibilityHidden(true)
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
