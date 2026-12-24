import BudgetBridgeCore
import SwiftUI

extension ProblemReport: Identifiable {
    public var id: String { text }
}

/// 不具合の報告に添える診断情報を見せ、GitHub の Issue を書く画面を開くシート。
///
/// 開くまでは、何も外へ渡さない。見せたものと渡すものが違わないよう、開いたときの内容を使う。
struct ProblemReportView: View {
    let report: ProblemReport
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var hasFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("不具合を報告").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("GitHub の Issue を書く画面を、ブラウザで開きます。起きたことを書き足して、投稿してください。")
            VStack(alignment: .leading, spacing: 6) {
                Text("添える診断情報").font(.headline)
                ScrollView {
                    Text(report.text)
                        .font(.callout.monospaced()).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(maxHeight: 220)
                .fixedSize(horizontal: false, vertical: true)
                .background(Look.well, in: .rect(cornerRadius: Look.controlRadius))
                Text("これがすべてです。予算や案件の名前、金額、フォルダの場所、メモは入っていません。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                Label("投稿には GitHub のアカウントが要ります。投稿した内容は、誰でも見られます。", systemImage: "globe")
                Label("「GitHub で開く」を押すと、投稿する前でも、上の診断情報が GitHub に渡ります。", systemImage: "paperplane")
                Label("文章や画像に、実際の予算・口座・取引の情報を入れないでください。", systemImage: "eye.slash")
            }
            .font(.callout).labelReservedIconWidth(18)
            if hasFailed {
                Label("ブラウザを開けませんでした", systemImage: "xmark.octagon.fill").foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("キャンセル", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("GitHub で開く", action: open)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(20)
        .frame(width: 520)
    }

    private func open() {
        guard let url = report.url else {
            hasFailed = true
            return
        }
        openURL(url) { isOpened in
            hasFailed = !isOpened
            if isOpened { dismiss() }
        }
    }
}
