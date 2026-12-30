import BudgetBridgeCore
import SwiftUI

/// 選んだ予算の残りと内訳。カンバンの上に出す。ラベルで絞り込んでも変わらない
struct BudgetHeader: View {
    /// 予算の金額の内訳の 1 つ。予算の金額のほかは、同じ案件を 2 つに数えない
    struct Figure: Hashable {
        enum Kind { case budget, deducted, considering, declined }

        let kind: Kind
        let yen: Int

        var name: String {
            switch kind {
            case .budget: "予算"
            case .deducted: "引いた額"
            case .considering: "検討中"
            case .declined: "見送り"
            }
        }

        /// 棒の中の色。棒に出ないものは `nil`
        var style: AnyShapeStyle? {
            switch kind {
            case .deducted: ChartStyle.used
            case .considering: ChartStyle.considering
            case .budget, .declined: nil
            }
        }

        /// 検討中と見送りは、あるときだけ出す
        static func all(of balance: Balance) -> [Figure] {
            let declined = balance.notDeducted - balance.considering
            return [
                Figure(kind: .budget, yen: balance.budget), Figure(kind: .deducted, yen: balance.deducted),
            ]
                + [
                    Figure(kind: .considering, yen: balance.considering),
                    Figure(kind: .declined, yen: declined),
                ].filter { $0.yen > 0 }
        }
    }

    /// 金額が無ければ `nil`
    let balance: Balance?
    /// 引いた額の、種別ごとの内訳。メモを読めていなければ `nil`
    var kinds: KindSpending?
    let schedule: BudgetSchedule
    let today: CalendarDate
    /// 日付を書いていないときに出す、年度末までの日数
    var yearText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let balance {
                VStack(alignment: .leading, spacing: 8) {
                    // 幅が足りなければ、内訳を次の行へ送る。詳細を開くとさらに狭くなるので、最後の形は幅に合わせて縮める
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .firstTextBaseline, spacing: 24) {
                            remaining(balance)
                            Spacer(minLength: 0)
                            figures(balance)
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            remaining(balance)
                            figures(balance)
                        }
                        narrow(balance)
                    }
                    BudgetBar(balance: balance, kinds: kinds, schedule: schedule, today: today)
                        .frame(height: Look.barHeight)
                    if let note = balance.consideringNote {
                        Text(note).font(.callout).foregroundStyle(.orange)
                    }
                }
            } else {
                Text("金額が無いので、残額は計算しません").foregroundStyle(.secondary)
            }
            if let kinds, !kinds.rows.isEmpty { KindSpendingView(spending: kinds) }
            dates
            ScheduleNotes(schedule: schedule)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .barPadding()
    }

    /// 日付が多くても幅に収まるように、1 つの文にして折り返す
    @ViewBuilder private var dates: some View {
        let lines = schedule.lines(on: today)
        if !lines.isEmpty {
            let text = lines.enumerated().reduce(Text(Image(systemName: "calendar"))) { text, item in
                let line = Text(item.element.text).foregroundStyle(
                    item.element.isPast ? .tertiary : .secondary)
                return Text("\(text)\(Text(item.offset == 0 ? "  " : "　"))\(line)")
            }
            VStack(alignment: .leading, spacing: 2) {
                text
                if let days = schedule.daysOverdue(on: today) { Text("終了を \(days) 日過ぎています") }
            }
            .font(.callout).foregroundStyle(.secondary).monospacedDigit()
        } else if schedule.problem == nil, let yearText {
            Label(yearText, systemImage: "calendar")
                .font(.callout).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    /// 引いた額を、棒の中で種別ごとに塗り分けているか
    private var isDivided: Bool { kinds?.isDivisible == true }

    private func remaining(_ balance: Balance) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            amount(balance)
            if balance.considering > 0 { AfterConsidering(balance: balance) }
        }
        .fixedSize()
    }

    private func amount(_ balance: Balance) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text("残り").foregroundStyle(.secondary)
            YenFigure(yen: balance.remaining, size: .title)
            // 何を数えていないかは、すぐ下の `NoticeBar` に出る
            if let note = balance.incompleteNote {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .help(note).accessibilityLabel(note)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func figures(_ balance: Balance) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            ForEach(Figure.all(of: balance), id: \.self) { FigureView(figure: $0, hidesUsedMark: isDivided) }
        }
        .fixedSize()
    }

    private func narrow(_ balance: Balance) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            amount(balance)
            if balance.considering > 0 { AfterConsidering(balance: balance) }
            let column = GridItem(.flexible(minimum: 0), alignment: .leading)
            LazyVGrid(columns: [column, column], alignment: .leading, spacing: 4) {
                ForEach(Figure.all(of: balance), id: \.self) {
                    FigureView(figure: $0, hidesUsedMark: isDivided)
                }
            }
        }
        .minimumScaleFactor(0.6)
    }
}

private struct FigureView: View {
    @Environment(\.amounts) private var amounts
    let figure: BudgetHeader.Figure
    /// 引いた額が 1 つの色で塗られていないので、色の印を付けない
    let hidesUsedMark: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let style = figure.style, !(hidesUsedMark && figure.kind == .deducted) {
                Circle().fill(style).frame(width: 8, height: 8)
            }
            Text(figure.name).foregroundStyle(.secondary)
            Text(amounts.text(figure.yen)).monospacedDigit()
        }
        .font(.callout).lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}

/// 引いた額を、種別ごとに並べる。幅に合わせて折り返す
private struct KindSpendingView: View {
    @Environment(\.amounts) private var amounts
    @Environment(\.kindColors) private var colors
    let spending: KindSpending

    var body: some View {
        // 折り返した表の基準の線は最後の行にあるので、印は上端で揃える
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "tag").foregroundStyle(.secondary).accessibilityHidden(true)
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 170), spacing: 16, alignment: .leading)],
                alignment: .leading, spacing: 4
            ) {
                ForEach(spending.rows, id: \.group) { row in
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if spending.isDivisible {
                            Circle().fill(ChartStyle.kind(row.group, in: spending, colors: colors))
                                .frame(width: 8, height: 8)
                        }
                        Text(row.group.name).foregroundStyle(.secondary)
                        Text(amounts.text(row.yen)).monospacedDigit()
                        if let share = spending.shareText(of: row) {
                            Text(share).foregroundStyle(.secondary).monospacedDigit()
                        }
                    }
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .font(.callout)
        .help("引いた額を、案件の種別ごとに足したもの。% は、引いた額のうちの割合")
        .accessibilityElement(children: .contain)
        .accessibilityLabel("種別ごとの引いた額")
    }
}
