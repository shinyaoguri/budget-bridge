import BudgetBridgeCore
import SwiftUI

/// 予算のうち引いた割合を、輪の塗りで表す。割合の出せない予算では、塗らない輪を出す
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

    @Environment(\.amounts) private var amounts
    /// 金額が無ければ `nil`
    let balance: Balance?
    /// 色の見え方を試すときの割合。残額の代わりに使う
    var sampleRatio: Double?
    /// 選ばれている行では背景がアクセント色になるので、輪を、ほかの文字と同じ色にする
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let isSelected = prominence == .increased
        let color = isSelected ? AnyShapeStyle(.primary) : ChartStyle.used
        ZStack {
            if let ratio = sampleRatio ?? balance?.usedRatio {
                let arcs = Arcs(ratio: ratio)
                // 左の一覧では重ねた色が混ざって濁るので、弧どうしを重ねない
                arc(from: 0, to: arcs.over, ChartStyle.over)
                arc(from: arcs.over, to: arcs.used, color)
                arc(from: arcs.used, to: 1, color.opacity(ChartStyle.remainingOpacity))
            } else {
                arc(from: 0, to: 1, .quaternary)
            }
        }
        .padding(Self.lineWidth / 2)
        .frame(width: 28, height: 28)
        .help(balance?.breakdown(amounts) ?? "")
        // 割合は隣に文字で出している
        .accessibilityHidden(true)
    }

    private static let lineWidth: CGFloat = 4

    /// 真上から時計回りに塗る
    private func arc(from start: Double, to end: Double, _ style: some ShapeStyle) -> some View {
        Circle().trim(from: start, to: end)
            .stroke(style, lineWidth: Self.lineWidth)
            .rotationEffect(.degrees(-90))
    }
}
