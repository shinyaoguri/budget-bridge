import SwiftUI

@main
struct BudgetBridgeApp: App {
    @State private var store = LedgerStore()
    @State private var isChoosingRoot = false

    var body: some Scene {
        Window("BudgetBridge", id: "main") {
            ContentView(isChoosingRoot: $isChoosingRoot)
                .environment(store)
                .frame(minWidth: 900, minHeight: 500)
        }
        .defaultSize(width: 1280, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {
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
