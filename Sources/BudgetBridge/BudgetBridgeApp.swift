import BudgetBridgeCore
import SwiftUI

@main
struct BudgetBridgeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var store: LedgerStore
    @State private var updater: Updater
    @State private var isChoosingRoot = false
    @State private var selection: BudgetSelection? = .all
    @State private var newCase: NewCase?

    init() {
        let store = LedgerStore()
        _store = State(initialValue: store)
        let updater = Updater()
        _updater = State(initialValue: updater)
        delegate.store = store
        updater.start()
    }

    var body: some Scene {
        Window("BudgetBridge", id: "main") {
            ContentView(isChoosingRoot: $isChoosingRoot, selection: $selection, newCase: $newCase)
                .environment(store)
                .environment(updater.update)
                .frame(minWidth: 900, minHeight: 500)
        }
        .defaultSize(width: 1280, height: 760)
        .commands {
            CommandGroup(after: .appInfo) {
                if updater.update.ready == nil {
                    Button("アップデートを確認…") { updater.check() }.disabled(!updater.update.canCheck)
                } else {
                    Button("更新して再起動") { updater.update.install() }
                }
            }
            CommandGroup(replacing: .newItem) {
                Button("新しい案件…") {
                    if let ledger = store.ledger { newCase = NewCase(in: ledger, budget: selection?.budget) }
                }
                .keyboardShortcut("n")
                .disabled(
                    store.ledger?.budgets.isEmpty != false || newCase != nil || store.heldSelection != nil)
                Button("管理するフォルダを選ぶ…") { isChoosingRoot = true }
                    .keyboardShortcut("o")
            }
            CommandGroup(before: .toolbar) {
                Button("読み直す") { Task { await store.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(store.root == nil)
            }
        }
    }
}
