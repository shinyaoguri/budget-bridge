import BudgetBridgeCore
import SwiftUI

/// 左の一覧の予算に行えること。
///
/// 足すときは、ここの `case` と `groups(for:)` に加える。動きは `SidebarView.perform` に書く。
enum BudgetCommand: Hashable {
    case edit, stageRules, moveUp, moveDown, delete

    var title: String {
        switch self {
        case .edit: "名前・金額・段階を変える…"
        case .stageRules: "残額から引く段階…"
        case .moveUp: "上へ"
        case .moveDown: "下へ"
        case .delete: "削除…"
        }
    }

    var systemImage: String {
        switch self {
        case .edit: "pencil"
        case .stageRules: "checklist"
        case .moveUp: "arrow.up"
        case .moveDown: "arrow.down"
        case .delete: "trash"
        }
    }

    var role: ButtonRole? { self == .delete ? .destructive : nil }

    /// macOS のメニューは `role` だけでは色を変えないので、文字に色を付ける
    fileprivate var menuTitle: AttributedString {
        var title = AttributedString(title)
        if role == .destructive { title.appKit.foregroundColor = .systemRed }
        return title
    }

    /// この予算に行えること。区切り線で分ける組ごとに、出す順に並べる
    ///
    /// - Parameter siblings: 同じまとまりの予算。出ている順
    static func groups(for budget: Budget, among siblings: [Budget]) -> [[BudgetCommand]] {
        // ルート自身が予算なら、名前を変えるか消すと、管理するフォルダを見失う
        let isRoot = budget.path.components.isEmpty
        var settings: [BudgetCommand] = []
        if !isRoot { settings.append(.edit) }
        if budget.amount != nil { settings.append(.stageRules) }
        var moves: [BudgetCommand] = []
        if let first = siblings.first, first.path != budget.path { moves.append(.moveUp) }
        if let last = siblings.last, last.path != budget.path { moves.append(.moveDown) }
        return [settings, moves, isRoot ? [] : [.delete]].filter { !$0.isEmpty }
    }
}

/// 予算の「…」と右クリックで、同じように出すメニューの中身
struct BudgetMenu: View {
    let groups: [[BudgetCommand]]
    let perform: (BudgetCommand) -> Void

    var body: some View {
        ForEach(groups, id: \.self) { group in
            Section {
                ForEach(group, id: \.self) { command in
                    Button(role: command.role) {
                        perform(command)
                    } label: {
                        Label {
                            Text(command.menuTitle)
                        } icon: {
                            Image(systemName: command.systemImage)
                        }
                    }
                }
            }
        }
    }
}
