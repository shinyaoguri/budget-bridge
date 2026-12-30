import SwiftUI

/// Mac ごとの設定。どの管理するフォルダでも同じものを使う
enum AppSetting {
    /// 案件に入れた書類の元を残すか。配ったアプリが書いた設定を読むので、変えない
    static let keepsOriginals = "keepsOriginalDocuments"
    /// 起動したときに、金額を隠しておくか
    static let hidesAmountsAtLaunch = "hidesAmountsAtLaunch"
    /// ほかのアプリに移ったら、金額を隠すか
    static let hidesAmountsOnLeaving = "hidesAmountsOnLeaving"
}

/// メニューの「設定…」で開く画面
struct SettingsView: View {
    @AppStorage(AppSetting.keepsOriginals) private var keepsOriginals = false

    var body: some View {
        Form {
            Picker("書類を案件に入れるとき", selection: $keepsOriginals) {
                Text("移す").tag(false)
                Text("写しを入れる").tag(true)
            }
            .pickerStyle(.radioGroup)
            Text(
                keepsOriginals
                    ? "元の書類は、元の場所に残ります。"
                    : "元の場所からは無くなり、元の書類はゴミ箱に残ります。メールの添付など、いつも写しを入れるものもあります。"
            )
            .font(.callout).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            AmountSettings()
        }
        .formStyle(.grouped)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
