import BudgetBridgeCore
import SwiftUI

@main
struct BudgetBridgeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var store: LedgerStore
    @State private var isChoosingRoot = false
    @State private var selection: BudgetSelection? = .all
    @State private var newCase: NewCase?

    init() {
        let store = LedgerStore()
        _store = State(initialValue: store)
        delegate.store = store
    }

    var body: some Scene {
        Window("BudgetBridge", id: "main") {
            ContentView(isChoosingRoot: $isChoosingRoot, selection: $selection, newCase: $newCase)
                .environment(store)
                .frame(minWidth: 900, minHeight: 500)
        }
        .defaultSize(width: 1280, height: 760)
        .commands {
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
