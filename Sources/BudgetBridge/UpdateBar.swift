import SwiftUI

/// 新しい版の準備ができたことを知らせる帯
struct UpdateBar: View {
    @Environment(AppUpdate.self) private var update

    var body: some View {
        if let ready = update.ready {
            HStack(spacing: 12) {
                Label("新しい版 \(ready.version) があります", systemImage: "arrow.down.app.fill").font(.headline)
                if let page = ready.page { Link("変更内容", destination: page) }
                Spacer()
                Button("更新して再起動") { update.install() }
                    .buttonStyle(.borderedProminent)
                    .help("押さなくても、次にアプリを終了したときに更新します")
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.tint.opacity(0.12))
        }
    }
}
