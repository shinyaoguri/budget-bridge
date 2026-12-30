import BudgetBridgeCore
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

/// メニューの「設定…」で開くウィンドウ。設定はすべてここに置き、ほかの画面からは、ここを開く (docs/decisions/0248)
struct SettingsView: View {
    @Environment(LedgerStore.self) private var store

    var body: some View {
        @Bindable var store = store
        TabView(selection: $store.settings.pane) {
            Tab("書類", systemImage: "doc", value: .documents) { DocumentSettingsView() }
            Tab("金額の表示", systemImage: "eye", value: .amounts) {
                Form { AmountSettings() }.formStyle(.grouped)
            }
            Tab("段階", systemImage: "rectangle.split.3x1", value: .stages) { StageSettingsView() }
            Tab("支出の種別", systemImage: "tag", value: .kinds) { KindSettingsView() }
        }
        // 高さが変わるとウィンドウは下へ伸び、小さい画面では「保存」が外に出るので、どれも同じ高さにする
        .frame(width: 640, height: 560)
        // フォルダを選び直したら、前のフォルダでの進み具合と理由を残さない
        .id(ObjectIdentifier(store))
        .dismissalConfirmationDialog(
            DiscardAlert.title, shouldPresent: store.settings.unsavedName != nil
        ) {
            Button("入力を捨てて閉じる", role: .destructive) { store.discardSettings() }
            Button("編集を続ける", role: .cancel) {}
        } message: {
            Text(DiscardAlert.message(folderName: store.settings.unsavedName ?? ""))
        }
    }
}

private struct DocumentSettingsView: View {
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
        }
        .formStyle(.grouped)
    }
}

/// どの予算でも使うものを変えるか、1 つの予算だけを変えるかを選ぶ欄
struct SettingsTargetPicker: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.amounts) private var amounts
    let commonTitle: String
    let target: SettingsTarget
    /// 保存していない入力があるか。あれば、失わないように選べなくする
    let isLocked: Bool
    /// ルート自身が予算のとき、それも選べるか
    var includesRoot = true
    let choose: (SettingsTarget, Ledger) -> Void

    var body: some View {
        let ledger = store.ledger ?? Ledger()
        Picker(
            "変えるもの",
            selection: Binding(get: { target }, set: { choose($0, store.ledger ?? Ledger()) })
        ) {
            Text(commonTitle).tag(SettingsTarget.common)
            ForEach(ledger.periodGroups.reversed(), id: \.path) { period in
                Section(amounts.hiding(in: period.displayName)) {
                    ForEach(period.budgets.filter { includesRoot || !$0.path.components.isEmpty }, id: \.path)
                    {
                        Text(amounts.hiding(in: $0.name)).tag(SettingsTarget.budget($0.path))
                    }
                }
            }
        }
        .disabled(isLocked)
        .help(isLocked ? "保存するか元に戻すと、選べます" : "")
    }
}

/// 段階か種別の設定を出せない理由
struct SettingsUnavailable: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.amounts) private var amounts

    var body: some View {
        Text(amounts.hiding(in: reason)).foregroundStyle(.secondary).padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var reason: String {
        if store.root == nil { return "管理するフォルダを選ぶと、変えられます" }
        if store.ledger == nil { return store.format.message ?? store.failure ?? "フォルダを読み込んでいます" }
        return "管理するフォルダか予算の「\(Memo.fileName)」を読めていないので、変えられません"
    }
}
