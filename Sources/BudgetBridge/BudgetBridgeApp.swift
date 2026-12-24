import BudgetBridgeCore
import SwiftUI

@main
struct BudgetBridgeApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var store: LedgerStore
    @State private var updater: Updater
    @State private var isChoosingRoot = false
    @State private var newCase: CaseEntry?
    @State private var isChoosingDocuments = false
    @State private var newBudget: NewBudget?
    @State private var folderEdit: FolderEdit?
    @State private var problemReport: ProblemReport?
    @State private var searchRequests = 0

    init() {
        let store = LedgerStore()
        _store = State(initialValue: store)
        let updater = Updater()
        _updater = State(initialValue: updater)
        delegate.store = store
        updater.start()
    }

    private var isShowingSheet: Bool {
        newCase != nil || newBudget != nil || folderEdit != nil || problemReport != nil
    }

    private var selection: BudgetSelection? { store.budgetSelection }

    /// 左で選んでいる予算の編集
    private var selectedBudgetEdit: BudgetEdit? {
        store.selectedBudget.flatMap { BudgetEdit($0, memo: store.ledger?.budgetMemos[$0.path]) }
    }

    private var canCreateCase: Bool {
        store.canCreateCase && !isShowingSheet
    }

    var body: some Scene {
        Window("BudgetBridge", id: "main") {
            ContentView(
                isChoosingRoot: $isChoosingRoot, isChoosingDocuments: $isChoosingDocuments,
                newCase: $newCase, newBudget: $newBudget, folderEdit: $folderEdit,
                problemReport: $problemReport, searchRequests: searchRequests
            )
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
                    if let ledger = store.ledger {
                        newCase = CaseEntry(new: NewCase(in: ledger, budget: selection?.budget))
                    }
                }
                .keyboardShortcut("n")
                .disabled(!canCreateCase)
                Button("書類から案件を作る…") { isChoosingDocuments = true }
                    .keyboardShortcut("n", modifiers: [.command, .shift])
                    .disabled(!canCreateCase)
                Button("新しい予算…") {
                    if let ledger = store.ledger {
                        newBudget = NewBudget(in: ledger, like: selection?.budget, today: .today)
                    }
                }
                .disabled(store.ledger == nil || isShowingSheet || store.heldSelection != nil)
                Button("予算の" + BudgetCommand.edit.title) {
                    folderEdit = selectedBudgetEdit.map(FolderEdit.budget)
                }
                .disabled(selectedBudgetEdit == nil || isShowingSheet || store.heldSelection != nil)
                Button("管理するフォルダを選ぶ…") { isChoosingRoot = true }
                    .keyboardShortcut("o")
            }
            CommandGroup(after: .textEditing) {
                Button("案件を探す") { searchRequests += 1 }
                    .keyboardShortcut("f")
                    .disabled(store.ledger == nil || isShowingSheet || store.heldSelection != nil)
            }
            CommandGroup(before: .toolbar) {
                Button("読み直す") { Task { await store.refresh() } }
                    .keyboardShortcut("r")
                    .disabled(store.root == nil)
            }
            CommandGroup(after: .help) {
                Button("不具合を報告…") { problemReport = store.problemReport() }
                    .disabled(isShowingSheet || store.heldSelection != nil)
            }
        }
    }
}
