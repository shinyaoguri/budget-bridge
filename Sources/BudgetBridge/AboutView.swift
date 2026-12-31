import SwiftUI

/// 「BudgetBridge について」に出すもの
struct AboutInfo {
    static let developer = (name: "shinyaoguri", url: URL(string: "https://github.com/shinyaoguri")!)
    /// 版ごとの変更内容のページ
    static let changesURL = URL(string: "https://github.com/shinyaoguri/budget-bridge/releases")!
    /// 開発を応援する人のためのページ。アプリからはブラウザで開くだけにする
    static let supportURL = URL(string: "https://github.com/sponsors/shinyaoguri")!

    let version: String
    /// 著作権の表示。開発者の名前から、その人のページを開ける
    let copyright: AttributedString

    init(info: [String: Any]) {
        version = info["CFBundleShortVersionString"] as? String ?? "0.0.0"
        var copyright = AttributedString(info["NSHumanReadableCopyright"] as? String ?? "")
        if let name = copyright.range(of: Self.developer.name) {
            copyright[name].link = Self.developer.url
        }
        self.copyright = copyright
    }

    static var current: AboutInfo { AboutInfo(info: Bundle.main.infoDictionary ?? [:]) }
}

/// 「BudgetBridge について」の画面。説明の文は置かず、名前だけを並べる
struct AboutView: View {
    static let windowID = "about"

    @Environment(\.openWindow) private var openWindow
    let info: AboutInfo

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 112, height: 112)
                .accessibilityHidden(true)
            Text("BudgetBridge")
                .font(.title.weight(.semibold))
                .padding(.top, 8)
            Link("バージョン \(info.version)", destination: AboutInfo.changesURL)
                .font(.callout)
                .help("変更内容を開く")
                .padding(.top, 2)
            VStack(spacing: 4) {
                Text(info.copyright).foregroundStyle(.secondary)
                Button("オープンソースライセンス") { openWindow(id: LicensesView.windowID) }
                    .buttonStyle(.link)
                Link("開発を応援する", destination: AboutInfo.supportURL)
                    .help("GitHub Sponsors を開く")
            }
            .font(.subheadline)
            .padding(.top, 24)
        }
        .padding(.top, 4)
        .padding(.bottom, 24)
        .frame(width: 280)
        .windowMinimizeBehavior(.disabled)
    }
}

/// メニューの「BudgetBridge について」
struct AboutMenuItem: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("BudgetBridge について") { openWindow(id: AboutView.windowID) }
    }
}
