import BudgetBridgeCore
import SwiftUI

/// 予算のうち引いた割合を、輪の塗りと % で表す。割合の出せない予算では何も出さない
///
/// 色の意味は `BudgetBar` と同じで、`ChartStyle` にまとめてある。
struct UsageRing: View {
    /// 1 周を予算としたときの、それぞれの弧の長さ
    struct Arcs: Equatable {
        let used: Double
        /// 予算を超えて引いた分。2 周目として `used` の上から塗り、2 倍を超えたら 1 周で止める
        let over: Double

        init(ratio: Double) {
            used = min(max(ratio, 0), 1)
            over = min(max(ratio - 1, 0), 1)
        }
    }

    let balance: Balance
    /// 選ばれている行では背景がアクセント色になるので、輪と % を、ほかの文字と同じ色にする
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        if let ratio = balance.usedRatio, let percent = balance.usedPercent, let text = balance.usedText {
            let arcs = Arcs(ratio: ratio)
            let isSelected = prominence == .increased
            let color = isSelected ? AnyShapeStyle(.primary) : ChartStyle.used
            ZStack {
                // 左の一覧では重ねた色が混ざって濁るので、弧どうしを重ねない
                arc(from: 0, to: arcs.over, ChartStyle.over)
                arc(from: arcs.over, to: arcs.used, color)
                arc(from: arcs.used, to: 1, color.opacity(ChartStyle.remainingOpacity))
                Text(percent)
                    .font(.system(size: 10, weight: .medium)).monospacedDigit()
                    .foregroundStyle(ratio > 1 && !isSelected ? AnyShapeStyle(.red) : AnyShapeStyle(.primary))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .padding(.horizontal, Self.lineWidth)
            }
            .padding(Self.lineWidth / 2)
            .frame(width: 38, height: 38)
            .help(text)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
        }
    }

    private static let lineWidth: CGFloat = 4

    /// 真上から時計回りに塗る
    private func arc(from start: Double, to end: Double, _ style: some ShapeStyle) -> some View {
        Circle().trim(from: start, to: end)
            .stroke(style, lineWidth: Self.lineWidth)
            .rotationEffect(.degrees(-90))
    }
}
