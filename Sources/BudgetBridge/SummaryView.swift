import BudgetBridgeCore
import Charts
import SwiftUI

/// すべての予算の規模と使い方。案件は出さず、予算を選んで見てもらう
///
/// 年度の違う予算を足しても使える額にならないので、まとまりをまたいだ総計は出さない。
struct SummaryView: View {
    /// 左の一覧と同じ順のまとまり
    let periods: [PeriodGroup]
    /// 予算ごとの残額
    let balance: (Budget) -> Balance?
    /// この予算のカンバンへ移る
    let open: (Budget) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if periods.count > 1 { PeriodComparison(periods: periods) }
                // 名前の順に並ぶので、最後がいちばん新しい
                ForEach(periods.reversed(), id: \.path) { period in
                    PeriodSummary(period: period, balance: balance, open: open)
                }
            }
            .frame(maxWidth: 960, alignment: .leading)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
    }
}

/// まとまりどうしの規模の比較
private struct PeriodComparison: View {
    let periods: [PeriodGroup]

    var body: some View {
        let scale = BudgetBar.scale(of: periods.compactMap(\.total))
        SummarySection("まとまりごとの規模") {
            VStack(spacing: 8) {
                ForEach(periods, id: \.path) { period in
                    BalanceRow(name: period.displayName, balance: period.total, scale: scale)
                }
            }
            BudgetBarLegend(balances: periods.compactMap(\.total))
        }
    }
}

private struct PeriodSummary: View {
    let period: PeriodGroup
    let balance: (Budget) -> Balance?
    let open: (Budget) -> Void

    var body: some View {
        let balances = period.budgets.compactMap(balance)
        let scale = BudgetBar.scale(of: balances)
        SummarySection(period.displayName) {
            if let total = period.total { PeriodFigures(total: total) }
            ForEach(period.totalNotes, id: \.self) { note in
                Text(note).font(.callout).foregroundStyle(.orange)
            }
            VStack(spacing: 2) {
                ForEach(period.budgets, id: \.path) { budget in
                    Button {
                        open(budget)
                    } label: {
                        BalanceRow(name: budget.name, balance: balance(budget), scale: scale, opens: true)
                            .padding(.vertical, 4).contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("この予算の案件を開く")
                }
            }
            if !balances.isEmpty {
                BudgetBarLegend(balances: balances)
                Divider()
                SpendingSection(spending: period.spending, budget: period.total?.budget ?? 0)
            }
        }
    }
}

private struct SummarySection<Content: View>: View {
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
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
    }
}

/// まとまりの合計。残りを大きく出す
private struct PeriodFigures: View {
    let total: Balance

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 28) {
            figure("残りの合計", total.remaining, font: .title.weight(.semibold))
                .foregroundStyle(total.remaining < 0 ? .red : .primary)
            figure("予算", total.budget)
            figure("引いた額", total.deducted)
            if total.notDeducted > 0 { figure("引いていない額", total.notDeducted) }
        }
    }

    private func figure(_ label: String, _ yen: Int, font: Font = .title3) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(yen.yenText).font(font).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
    }
}

/// 名前、横棒、残り、引いた割合の 1 行
private struct BalanceRow: View {
    let name: String
    /// 金額が無ければ `nil`
    let balance: Balance?
    let scale: Int
    var opens = false

    var body: some View {
        HStack(spacing: 12) {
            Text(name).lineLimit(2).frame(width: 180, alignment: .leading)
            if let balance {
                BudgetBar(balance: balance, scale: scale).frame(height: 14)
                VStack(alignment: .trailing, spacing: 1) {
                    HStack(spacing: 4) {
                        if balance.remaining < 0 || balance.isIncomplete {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(balance.remaining < 0 ? .red : .orange)
                                .accessibilityLabel(balance.remaining < 0 ? "超過" : "不完全")
                        }
                        Text("残り \(balance.remaining.yenText)").monospacedDigit()
                    }
                    if let used = balance.usedText {
                        Text(used).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .lineLimit(1).frame(width: 170, alignment: .trailing)
            } else {
                Text("金額が無いので、残額は計算しません").font(.callout).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            if opens {
                Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
        }
        .help(balance?.breakdown ?? "")
        .accessibilityElement(children: .combine)
    }
}

/// 予算の大きさを長さで、引いた額を塗りで表す横棒。同じ `scale` の棒どうしは、長さを比べられる
struct BudgetBar: View {
    /// 棒の全体を 1 としたときの、それぞれの長さ
    struct Lengths: Equatable {
        /// 予算の中で引いた額
        let used: Double
        let remaining: Double
        /// 予算を超えて引いた額
        let over: Double

        init(_ balance: Balance, scale: Int) {
            let length = { (yen: Int) in scale > 0 ? Double(max(yen, 0)) / Double(scale) : 0 }
            used = length(min(balance.deducted, balance.budget))
            remaining = length(balance.remaining)
            over = length(-balance.remaining)
        }
    }

    let balance: Balance
    let scale: Int

    /// いちばん長い棒が、ちょうど収まる縮尺
    static func scale(of balances: [Balance]) -> Int {
        balances.map { max($0.budget, $0.deducted) }.max() ?? 0
    }

    var body: some View {
        let lengths = Lengths(balance, scale: scale)
        GeometryReader { space in
            HStack(spacing: 2) {
                segment(lengths.used, .tint, in: space.size.width)
                segment(lengths.remaining, .tint.opacity(0.22), in: space.size.width)
                segment(lengths.over, .red, in: space.size.width)
            }
        }
        // 金額は隣に文字で出している
        .accessibilityHidden(true)
    }

    @ViewBuilder private func segment(_ length: Double, _ style: some ShapeStyle, in width: Double)
        -> some View
    {
        if length > 0 {
            RoundedRectangle(cornerRadius: 3).fill(style).frame(width: max(length * (width - 2), 2))
        }
    }
}

private struct BudgetBarLegend: View {
    let balances: [Balance]

    var body: some View {
        HStack(spacing: 14) {
            item("引いた額", .tint)
            item("残り", .tint.opacity(0.22))
            if balances.contains(where: { $0.remaining < 0 }) { item("予算を超えた額", .red) }
        }
        .font(.caption).foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }

    private func item(_ name: String, _ style: some ShapeStyle) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(style).frame(width: 10, height: 10)
            Text(name)
        }
    }
}

/// 引いた額の月ごとの累計
private struct SpendingSection: View {
    let spending: Spending
    /// 金額のある予算の合計
    let budget: Int
    /// 指している月。無ければ最後の月のことを書く
    @State private var pointed: Int?

    private var months: [Spending.Month] { spending.months }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("引いた額の推移").font(.headline)
                Spacer()
                if let shown = pointed.flatMap({ months.indices.contains($0) ? months[$0] : nil })
                    ?? months.last
                {
                    Text(shown.display).font(.callout).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if months.isEmpty {
                Text(spending.undatedCount == 0 ? "残額から引いた案件は、まだありません" : "日付のある案件が無いので、推移を出せません")
                    .foregroundStyle(.secondary)
            } else {
                chart.frame(height: 200)
            }
            if let note = spending.undatedNote {
                Text(note).font(.callout).foregroundStyle(.orange)
            }
            if !months.isEmpty {
                Text("今引いている案件を、名前にある日付の月で積んだものです。その時点の残額ではありません。")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var chart: some View {
        Chart {
            RuleMark(y: .value("予算", budget))
                .foregroundStyle(.secondary).lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                .annotation(position: .top, alignment: .leading) {
                    Text("予算 \(budget.yenText)").font(.caption).foregroundStyle(.secondary)
                }
            ForEach(Array(months.enumerated()), id: \.element.month) { index, month in
                LineMark(x: .value("月", Double(index)), y: .value("累計", month.cumulative))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                PointMark(x: .value("月", Double(index)), y: .value("累計", month.cumulative))
                    .symbolSize(index == pointed ? 90 : 40)
                    .accessibilityLabel(month.month.display)
                    .accessibilityValue(month.display)
            }
            .foregroundStyle(.tint)
        }
        .chartXScale(domain: -0.5...(Double(months.count) - 0.5))
        // 予算の線の上に、文字の入る余白を残す
        .chartYScale(domain: 0...(Double(max(budget, months.last?.cumulative ?? 0, 1)) * 1.15))
        .chartXAxis {
            // 名前が重ならないよう、多ければ間引く
            AxisMarks(
                values: stride(from: 0, to: months.count, by: (months.count + 11) / 12).map(Double.init)
            ) {
                if let index = $0.as(Double.self) {
                    AxisValueLabel(months[Int(index)].month.display, anchor: .top)
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) {
                AxisGridLine()
                if let yen = $0.as(Int.self) { AxisValueLabel(yen.yenText) }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { space in
                Rectangle().fill(.clear).contentShape(.rect).onContinuousHover { phase in
                    guard case .active(let place) = phase, let plot = proxy.plotFrame,
                        let x: Double = proxy.value(atX: place.x - space[plot].minX)
                    else {
                        pointed = nil
                        return
                    }
                    pointed = min(max(Int(x.rounded()), 0), months.count - 1)
                }
            }
        }
    }
}
