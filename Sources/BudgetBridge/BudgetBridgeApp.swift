import BudgetBridgeCore
import SwiftUI

@main
struct BudgetBridgeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var opened: OpenedRoot
    @State private var updater: Updater
    @State private var sheets: SheetPresenter
    @State private var privacy: AmountPrivacy
    @State private var searchRequests = 0

    init() {
        let opened = OpenedRoot()
        _opened = State(initialValue: opened)
        _sheets = State(initialValue: SheetPresenter { opened.store })
        let updater = Updater()
        _updater = State(initialValue: updater)
        let privacy = AmountPrivacy()
        _privacy = State(initialValue: privacy)
        delegate.store = { opened.store }
        delegate.amounts = { privacy.amounts }
        updater.start()
    }

    var body: some Scene {
        Window("BudgetBridge", id: "main") {
            ContentView(searchRequests: searchRequests)
                .environment(opened)
                .environment(opened.store)
                .environment(sheets)
                .environment(updater.update)
                .environment(privacy)
                .frame(minWidth: 900, minHeight: 500)
        }
        .defaultSize(width: 1280, height: 760)
        .commands {
            CommandGroup(replacing: .appInfo) { AboutMenuItem() }
            CommandGroup(after: .appInfo) {
                if updater.update.ready == nil {
                    Button("アップデートを確認…") { updater.check() }.disabled(!updater.update.canCheck)
                } else {
                    Button("更新して再起動") { updater.update.install() }
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("新しい案件…") { sheets.createCase() }
                    .keyboardShortcut("n")
                    .disabled(!sheets.canCreateCase)
                Button("書類から案件を作る…") { sheets.open(.documents) }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(!sheets.canCreateCase)
                Button("新しい予算…") { sheets.createBudget() }
                    .disabled(!sheets.canCreateBudget)
                Button("予算の" + BudgetCommand.edit.title) { sheets.editSelectedBudget() }
                    .disabled(!sheets.canEditSelectedBudget)
                Button("予算の" + BudgetCommand.color.title) { sheets.chooseColorOfSelectedBudget() }
                    .disabled(!sheets.canEditSelectedBudget)
                Button(BudgetCommand.kinds.title) { sheets.editKindsOfSelectedBudget() }
                    .disabled(!sheets.canEditSelectedBudget)
                Button("管理するフォルダを選ぶ…") { sheets.open(.root) }
                    .keyboardShortcut("o")
                    .disabled(!sheets.canOpen)
            }
            CommandGroup(after: .textEditing) {
                Button("案件を探す") { searchRequests += 1 }
                    .keyboardShortcut("f")
                    .disabled(opened.store.ledger == nil || !sheets.canOpen)
            }
            CommandGroup(before: .toolbar) {
                Button("読み直す") { Task { await opened.store.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(opened.store.root == nil)
                Button(privacy.toggleTitle) { privacy.toggle() }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
            }
            CommandGroup(after: .help) {
                Button("不具合を報告…") { sheets.reportProblem() }
                    .disabled(!sheets.canOpen)
            }
        }

        Settings { SettingsView() }

        Window("BudgetBridge について", id: AboutView.windowID) { AboutView(info: .current) }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(.suppressed)
            // 「ウインドウ」メニューには並べない
            .commandsRemoved()

        Window("オープンソースライセンス", id: LicensesView.windowID) { LicensesView() }
            .defaultSize(width: 760, height: 520)
            .restorationBehavior(.disabled)
            .defaultLaunchBehavior(.suppressed)
            .commandsRemoved()
    }
}
