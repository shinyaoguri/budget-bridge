import BudgetBridgeCore
import SwiftUI

/// グラフの色の意味。左の一覧の輪とサマリーの棒で揃える
enum ChartStyle {
    static let remainingOpacity = 0.22
    static let used = AnyShapeStyle(.tint)
    static let considering = AnyShapeStyle(.tint.opacity(0.55))
    static let remaining = AnyShapeStyle(.tint.opacity(remainingOpacity))
    static let over = AnyShapeStyle(.red)
}

/// サマリーの 1 枚。「ヘルスケア」のように、何の数字かを色の付いた印と見出しで示す
struct SummaryCard<Content: View>: View {
    let title: String
    let symbol: String
    let color: AnyShapeStyle
    /// 見出しの右に小さく添えるもの
    var detail: String?
    @ViewBuilder let content: Content
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Label(title, systemImage: symbol)
                    .font(.headline).foregroundStyle(color)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                if let detail {
                    Text(detail).font(.callout).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(colorScheme == .dark ? Color.white.opacity(0.07) : .white, in: .rect(cornerRadius: 14))
    }
}

/// カードを浮かせて見せる、サマリーの地の色
struct SummaryBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View { colorScheme == .dark ? Color.clear : Color(white: 0.95) }
}

/// 大きな数字に、小さな灰色の単位を添えた金額
struct YenFigure: View {
    let yen: Int
    var size: Font.TextStyle = .title3
    /// 負なら赤にする
    var warnsNegative = true
    var isApproximate = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text((isApproximate ? "約" : "") + yen.formatted(.number.grouping(.automatic)))
                .font(.system(size, design: .rounded).weight(.semibold)).monospacedDigit()
                .foregroundStyle(warnsNegative && yen < 0 ? .red : .primary)
            Text("円").font(.caption.weight(.medium)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel((isApproximate ? "約" : "") + yen.yenText)
    }
}
