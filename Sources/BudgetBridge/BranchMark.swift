import SwiftUI

/// 段階の枝の印。色だけでは見分けにくいので、英字も出す
struct BranchMark: View {
    let branch: Character

    var body: some View {
        Image(systemName: Self.symbol(of: branch)).foregroundStyle(Self.color(of: branch))
            .accessibilityLabel(Self.name(of: branch))
    }

    /// 記号の絵柄に合わせて、大文字で書く
    static func name(of branch: Character) -> String { "枝 \(branch.uppercased())" }

    static func symbol(of branch: Character) -> String { "\(branch).circle.fill" }

    static func color(of branch: Character) -> Color {
        let index = Int(branch.asciiValue ?? 0) - Int(Character("a").asciiValue ?? 0)
        return colors[max(index, 0) % colors.count]
    }

    private static let colors: [Color] = [.blue, .orange, .green, .purple, .pink, .teal]
}

/// 段階の名前。枝の段階なら印を付ける
struct StageLabel: View {
    let name: String
    let branch: Character?

    var body: some View {
        if let branch {
            Label {
                Text(name)
            } icon: {
                BranchMark(branch: branch)
            }
            // macOS 27 からは、書かないとメニューの中で印が隠れる
            .labelStyle(.titleAndIcon)
        } else {
            Text(name)
        }
    }
}
