import AppKit
import BudgetBridgeCore
import SwiftUI

/// 確かめてほしいことの件数。押すと一覧が開く
struct NoticeBar: View {
    @Environment(LedgerStore.self) private var store
    let ledger: Ledger
    /// この中にあるものだけを出す
    let scope: FolderPath

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let problem = store.problem {
                HStack {
                    Label(problem, systemImage: "xmark.octagon.fill").foregroundStyle(.red)
                    Button("閉じる", systemImage: "xmark") { store.problem = nil }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            if let notice = store.notice {
                HStack {
                    Label(notice, systemImage: "checkmark.circle")
                    Button("閉じる", systemImage: "xmark") { store.notice = nil }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            notices
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    private var notices: some View {
        HStack(spacing: 12) {
            let notices = Notices(
                ledger: ledger, scope: scope, exclusions: store.exclusions ?? [],
                exists: { store.urls[$0] != nil })
            NoticeButton(
                "確認が必要", systemImage: "exclamationmark.triangle.fill", color: .orange,
                rows: notices.reviews)
            NoticeButton("未取得", systemImage: "icloud.and.arrow.down", color: .blue, rows: notices.unread)
            NoticeButton(
                "残額に数えていないもの", systemImage: "yensign.circle", color: .orange, rows: notices.uncounted)
            NoticeButton("その他のフォルダ", systemImage: "folder", color: .secondary, rows: notices.others)
            if notices.isEmpty {
                Label("確認が必要なものはありません", systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
            NoticeButton("対象外", systemImage: "eye.slash", color: .secondary, rows: notices.excluded)
            if let failure = store.failure {
                Label("読み直せません。前の結果を表示しています", systemImage: "wifi.exclamationmark")
                    .foregroundStyle(.red).help(failure)
            }
        }
    }
}

/// 範囲の中の知らせを、一覧の行にしたもの
struct Notices {
    struct Row: Hashable, Identifiable {
        enum Action { case exclude, include }

        let path: FolderPath
        let message: String?
        var action: Action?
        var id: Self { self }
    }

    var reviews: [Row]
    var unread: [Row]
    var uncounted: [Row]
    var others: [Row]
    /// 人が管理の対象から外したもの。確かめてほしいことではないので、`isEmpty` には含めない
    var excluded: [Row]

    var isEmpty: Bool { reviews.isEmpty && unread.isEmpty && uncounted.isEmpty && others.isEmpty }

    /// - Parameter exists: その場所に、フォルダが見つかっているか
    init(
        ledger: Ledger, scope: FolderPath, exclusions: [FolderPath] = [],
        exists: (FolderPath) -> Bool = { _ in true }
    ) {
        reviews = ledger.reviews.filter { $0.path.isInside(scope) }
            .map {
                // ルート自身は対象外にできない
                let canExclude = $0.reason.allowsExclusion && !$0.path.components.isEmpty
                return Row(path: $0.path, message: $0.reason.message, action: canExclude ? .exclude : nil)
            }
        // 一覧を読めていないことは、どの予算を見ていても関わる
        let list = FolderPath([ExclusionList.fileName])
        unread = ledger.unread.filter { $0 == list || $0.isInside(scope) }
            .map { path in
                let message: String? =
                    if path == list {
                        "読めていないので、対象外にしたものも混ざっているかもしれません"
                    } else if path.name == BalanceRules.fileName {
                        Ledger.unreadRulesMessage
                    } else {
                        nil
                    }
                return Row(path: path, message: message)
            }
        others = ledger.others.filter { $0.isInside(scope) }
            .map { Row(path: $0, message: nil, action: .exclude) }
        excluded = exclusions.filter { $0.isInside(scope) }
            .map { path in
                // まだ中を読めていない場所なら、無いとは言えない
                let isMissing = !exists(path) && !ledger.unread.contains { path.isInside($0) }
                return Row(
                    path: path, message: isMissing ? "見つかりません。名前が変わったか、動かされたかもしれません" : nil,
                    action: .include)
            }
        let cases = Set(ledger.budgets.flatMap(\.cases).map(\.path))
        uncounted = ledger.budgets.filter { $0.path.isInside(scope) }
            .flatMap { ledger.balance(of: $0)?.uncounted ?? [] }
            .map { path in
                let isCase = cases.contains(path)
                return Row(
                    path: path, message: ledger.uncountedReason(at: path), action: isCase ? .exclude : nil)
            }
    }
}

private struct NoticeButton: View {
    @Environment(LedgerStore.self) private var store
    let title: String
    let systemImage: String
    let color: Color
    let rows: [Notices.Row]
    @State private var isOpen = false

    init(_ title: String, systemImage: String, color: Color, rows: [Notices.Row]) {
        self.title = title
        self.systemImage = systemImage
        self.color = color
        self.rows = rows
    }

    var body: some View {
        if !rows.isEmpty {
            Button {
                isOpen.toggle()
            } label: {
                Label("\(title) \(rows.count)", systemImage: systemImage).foregroundStyle(color)
            }
            .popover(isPresented: $isOpen, arrowEdge: .bottom) { list }
        }
    }

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(rows) { row in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.path.name ?? "選んだフォルダ")
                            if let message = row.message {
                                Text(message).font(.callout).foregroundStyle(color)
                            }
                            if !row.path.parent.components.isEmpty {
                                Text(row.path.parent.description).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 16)
                        if let action = row.action {
                            Button(action == .exclude ? "対象外にする" : "対象に戻す") {
                                Task { await store.setExcluded(action == .exclude, row.path) }
                            }
                            .help(
                                action == .exclude
                                    ? "フォルダはそのままで、一覧と残額に出さなくします" : "もう一度、一覧と残額に出します")
                        }
                        if let url = store.urls[row.path] {
                            Button("Finder で表示", systemImage: "magnifyingglass") {
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            }
                            .labelStyle(.iconOnly).help("Finder で表示")
                        }
                    }
                    Divider()
                }
            }
            .padding(16)
        }
        .frame(width: 460).frame(maxHeight: 420)
    }
}
