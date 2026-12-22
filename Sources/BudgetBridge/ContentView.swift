import AppKit
import BudgetBridgeCore
import SwiftUI

/// 左で選んだ、カンバンに出す範囲
enum BudgetSelection: Hashable {
    case all
    case budget(FolderPath)
}

struct ContentView: View {
    @Environment(LedgerStore.self) private var store
    @Binding var isChoosingRoot: Bool
    @Environment(\.undoManager) private var undoManager
    @State private var selection: BudgetSelection? = .all

    var body: some View {
        Group {
            if store.root == nil {
                ContentUnavailableView {
                    Label("管理するフォルダを選んでください", systemImage: "folder")
                } description: {
                    Text("予算と段階のフォルダが入っている、いちばん上のフォルダを選びます。フォルダが変わるのは、案件を動かしたときだけです。")
                } actions: {
                    Button("フォルダを選ぶ…") { isChoosingRoot = true }
                        .buttonStyle(.borderedProminent)
                }
            } else {
                main
            }
        }
        .fileImporter(isPresented: $isChoosingRoot, allowedContentTypes: [.folder]) { result in
            guard case .success(let url) = result else { return }
            selection = .all
            Task { await store.choose(url) }
        }
        .onChange(of: undoManager, initial: true) { store.undoManager = undoManager }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) {
            _ in
            Task { await store.refresh() }
        }
        .task {
            // 別の Mac での変更は通知されるとは限らないので、前面にいる間は一定間隔でも読む
            await refreshInBackground()
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if NSApp.isActive { await refreshInBackground() }
            }
        }
    }

    /// 取得が止まっても、次の読み直しまで止めない
    private func refreshInBackground() async {
        Task { await store.refresh() }
    }

    private var main: some View {
        @Bindable var store = store
        return NavigationSplitView {
            SidebarView(selection: $selection)
                .navigationSplitViewColumnWidth(min: 220, ideal: 270)
        } detail: {
            VStack(spacing: 0) {
                if let ledger = store.ledger {
                    NoticeBar(ledger: ledger, scope: scope)
                    Divider()
                    BoardView(
                        board: Board(budgets: budgets(in: ledger)), hasUnread: !ledger.unread.isEmpty,
                        selectedCase: $store.selectedCase)
                } else if let failure = store.failure {
                    ContentUnavailableView {
                        Label("フォルダを読めません", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("フォルダを選び直す…") { isChoosingRoot = true }
                    }
                } else {
                    ProgressView("読み込み中").frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(title)
            .navigationSubtitle(status)
            .toolbar {
                Button("読み直す", systemImage: "arrow.clockwise") { Task { await store.refresh() } }
            }
        }
        .inspector(isPresented: .constant(selectedItem != nil)) {
            if let selectedItem {
                CaseDetailView(card: selectedItem) { store.selectedCase = nil }
                    .inspectorColumnWidth(min: 260, ideal: 310, max: 460)
            }
        }
    }

    /// 選んだ予算。フォルダが改名されて見つからなければ、すべてを出す
    private var selectedBudget: Budget? {
        guard case .budget(let path) = selection else { return nil }
        return store.ledger?.budgets.first { $0.path == path }
    }

    private var scope: FolderPath { selectedBudget?.path ?? FolderPath() }

    private func budgets(in ledger: Ledger) -> [Budget] { selectedBudget.map { [$0] } ?? ledger.budgets }

    private var selectedItem: Board.Card? {
        guard let selectedCase = store.selectedCase, let ledger = store.ledger else { return nil }
        return Board(budgets: budgets(in: ledger)).columns.lazy.flatMap(\.cards).first {
            $0.id == selectedCase
        }
    }

    private var title: String { selectedBudget?.name ?? "すべての予算" }

    private var status: String {
        if store.isFetching { return "取得しています…" }
        guard let lastRead = store.lastRead else { return "" }
        return "\(lastRead.formatted(date: .omitted, time: .shortened)) に読み込み"
    }
}
