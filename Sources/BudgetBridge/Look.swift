import AppKit
import SwiftUI

/// 画面どうしで揃える大きさと色。ここに無い角丸や面の色を、画面ごとに書かない
///
/// 色は、人が予算に付けた色のほかはシステムの色だけを使い、ダークモードと「コントラストを上げる」に従わせる。
enum Look {
    /// サマリーのカードと、カンバンの列
    static let panelRadius: CGFloat = 16
    /// 列の中のカード。列の余白だけ内側にあるので、その分だけ小さくして、角の丸みを揃える
    static let cardRadius: CGFloat = panelRadius - panelPadding
    /// 一覧の行や、小さな欄
    static let controlRadius: CGFloat = 6
    /// カンバンの列の、内側の余白
    static let panelPadding: CGFloat = 8
    /// 右の画面の、左右の余白
    static let margin: CGFloat = 16
    /// 使い方を割合で表す棒の太さ
    static let barHeight: CGFloat = 10

    /// カードを載せる、少し沈んだ面
    static let well = Color(nsColor: .tertiarySystemFill)
    /// `well` に載せるカードの面。ダークモードでは、下の面より明るくして浮かせる
    static let raised = Color(
        nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? .tertiarySystemFill : .controlBackgroundColor
        })
}

extension View {
    /// `Look.well` に載せるカードにする。縁は、選んだときと「コントラストを上げる」のときだけ付ける
    func raisedCard(radius: CGFloat, isSelected: Bool = false) -> some View {
        modifier(RaisedCard(radius: radius, isSelected: isSelected))
    }

    /// 右の画面の上下に出す帯の余白
    func barPadding() -> some View { padding(.horizontal, Look.margin).padding(.vertical, 8) }
}

private struct RaisedCard: ViewModifier {
    let radius: CGFloat
    let isSelected: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius).fill(Look.raised)
                    .shadow(color: .black.opacity(0.1), radius: 1, y: 0.5)
            }
            .overlay {
                if isSelected {
                    RoundedRectangle(cornerRadius: radius).strokeBorder(.tint, lineWidth: 2)
                } else if contrast == .increased {
                    RoundedRectangle(cornerRadius: radius).strokeBorder(.separator)
                }
            }
    }
}
