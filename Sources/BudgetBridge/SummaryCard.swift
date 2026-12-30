import AppKit
import BudgetBridgeCore
import SwiftUI

/// グラフの色の意味。左の一覧の輪とサマリーの棒で揃える
enum ChartStyle {
    static let remainingOpacity = 0.22
    static let used = AnyShapeStyle(.tint)
    static let considering = AnyShapeStyle(.tint.opacity(0.55))
    static let remaining = AnyShapeStyle(.tint.opacity(remainingOpacity))
    static let over = AnyShapeStyle(.red)

    /// 種別の色。隣どうしは、色覚の違いがあっても見分けられる並びにしてあるので、順番を変えない。
    /// 赤は、予算を超えた額に使うので入れない
    private static let kinds: [Color] = [
        kind(0x257DE0, dark: 0x338CED), kind(0xF47230, dark: 0xE76624), kind(0x00B894, dark: 0x00A888),
        kind(0xF2A600, dark: 0xD28E05), kind(0xEE7FAC, dark: 0xE24D8B), kind(0x008A17, dark: 0x0AAC23),
        kind(0x6A4CE2, dark: 0x9887EF),
    ]

    static func kind(
        _ group: KindSpending.Group, in spending: KindSpending, colors: KindColors
    ) -> AnyShapeStyle {
        guard case .kind(let name) = group, let position = spending.position(of: group) else {
            return AnyShapeStyle(.gray.opacity(group == .several ? 0.9 : 0.5))
        }
        return AnyShapeStyle(kind(at: position, chosen: colors[name]))
    }

    /// 選んだ色が無ければ標準の色。標準の色が足りない分は、同じ色を 2 つの種別に使わず、灰色にする
    ///
    /// - Parameter position: 予算の種別の一覧での順番
    static func kind(at position: Int, chosen: BudgetColor?) -> Color {
        if let chosen { return Color(chosen) }
        return kinds.indices.contains(position) ? kinds[position] : .gray.opacity(0.7)
    }

    private static func kind(_ light: UInt32, dark: UInt32) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
                let part = { (shift: UInt32) in CGFloat((value >> shift) & 0xFF) / 255 }
                return NSColor(srgbRed: part(16), green: part(8), blue: part(0), alpha: 1)
            })
    }
}

/// サマリーの 1 枚。「ヘルスケア」のように、何の数字かを色の付いた印と見出しで示す
struct SummaryCard<Content: View>: View {
    let title: String
    let symbol: String
    let color: AnyShapeStyle
    /// 見出しの右に小さく添えるもの
    var detail: String?
    @ViewBuilder let content: Content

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
        .raisedCard(radius: Look.panelRadius)
    }
}

/// 大きな数字に、小さな灰色の単位を添えた金額
struct YenFigure: View {
    @Environment(\.amounts) private var amounts
    let yen: Int
    var size: Font.TextStyle = .title3
    var isApproximate = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 2) {
            Text((isApproximate && amounts == .shown ? "約" : "") + amounts.number(yen))
                .font(.system(size, design: .rounded).weight(.semibold)).monospacedDigit()
                .foregroundStyle(yen < 0 ? .red : .primary)
            Text("円").font(.caption.weight(.medium)).foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            amounts == .hidden ? "隠している金額" : amounts.text(yen, isApproximate: isApproximate))
    }
}
