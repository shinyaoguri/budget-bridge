import SwiftUI

/// 使っているオープンソースのライセンス
struct License: Equatable {
    let name: String
    let site: URL
    let text: String

    /// 今あるものを読む。増やすときは、ここに 1 つ足す
    static func all() -> [License] {
        [
            // `build-app.sh` がアプリに入れる。組み立てていないアプリには無い
            License(
                name: "Sparkle", site: URL(string: "https://sparkle-project.org")!,
                file: Bundle.main.url(forResource: "Sparkle-LICENSE", withExtension: "txt"))
        ].compactMap { $0 }
    }
}

extension License {
    /// 文のファイルが無ければ `nil`
    init?(name: String, site: URL, file: URL?) {
        guard let file, let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
        self.init(name: name, site: site, text: text)
    }
}

/// 「オープンソースライセンス」の画面。左の一覧で選んだものの全文を、右に出す
struct LicensesView: View {
    static let windowID = "licenses"

    @State private var licenses: [License] = []
    @State private var selection: String?

    var body: some View {
        NavigationSplitView {
            List(licenses, id: \.name, selection: $selection) { Text($0.name) }
                .navigationSplitViewColumnWidth(min: 140, ideal: 160, max: 240)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            if let license = licenses.first(where: { $0.name == selection }) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Link(license.name, destination: license.site)
                            .font(.title2.weight(.semibold))
                        Text(license.text)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(24)
                }
                // 選び直したら、先頭から見せる
                .id(license.name)
            }
        }
        .frame(minWidth: 560, minHeight: 320)
        .onAppear {
            licenses = License.all()
            selection = selection ?? licenses.first?.name
        }
    }
}
