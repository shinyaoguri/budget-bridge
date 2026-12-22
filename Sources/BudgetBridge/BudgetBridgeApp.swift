import BudgetBridgeCore
import SwiftUI

@main
struct BudgetBridgeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var store: LedgerStore
    @State private var isChoosingRoot = false
    @State private var selection: BudgetSelection? = .all
    @State private var newCase: NewCase?
    @State private var newBudget: NewBudget?

    init() {
        let store = LedgerStore()
        _store = State(initialValue: store)
        delegate.store = store
    }

    private var isShowingSheet: Bool { newCase != nil || newBudget != nil }

    var body: some Scene {
        Window("BudgetBridge", id: "main") {
            ContentView(
                isChoosingRoot: $isChoosingRoot, selection: $selection, newCase: $newCase,
                newBudget: $newBudget
            )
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
                    store.ledger?.budgets.isEmpty != false || isShowingSheet || store.heldSelection != nil)
                Button("新しい予算…") {
                    if let ledger = store.ledger {
                        newBudget = NewBudget(in: ledger, like: selection?.budget, today: .today)
                    }
                }
                .disabled(store.ledger == nil || isShowingSheet || store.heldSelection != nil)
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
