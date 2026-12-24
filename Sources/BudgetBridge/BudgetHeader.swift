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

    var body: some View {
        Group {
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
                    BudgetBar(balance: balance, elapsed: nil).frame(height: Look.barHeight)
                    if let note = balance.consideringNote {
                        Text(note).font(.callout).foregroundStyle(.orange)
                    }
                }
            } else {
                Text("金額が無いので、残額は計算しません").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .barPadding()
    }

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
            ForEach(Figure.all(of: balance), id: \.self) { FigureView(figure: $0) }
        }
        .fixedSize()
    }

    private func narrow(_ balance: Balance) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            amount(balance)
            if balance.considering > 0 { AfterConsidering(balance: balance) }
            let column = GridItem(.flexible(minimum: 0), alignment: .leading)
            LazyVGrid(columns: [column, column], alignment: .leading, spacing: 4) {
                ForEach(Figure.all(of: balance), id: \.self) { FigureView(figure: $0) }
            }
        }
        .minimumScaleFactor(0.6)
    }
}

private struct FigureView: View {
    let figure: BudgetHeader.Figure

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            if let style = figure.style { Circle().fill(style).frame(width: 8, height: 8) }
            Text(figure.name).foregroundStyle(.secondary)
            Text(figure.yen.yenText).monospacedDigit()
        }
        .font(.callout).lineLimit(1)
        .accessibilityElement(children: .combine)
    }
}
