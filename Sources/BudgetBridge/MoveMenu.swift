import BudgetBridgeCore
import CoreTransferable
import SwiftUI
import UniformTypeIdentifiers

/// ドラッグで運ぶ、案件の位置
struct CaseReference: Codable, Transferable {
    let components: [String]

    init(_ path: FolderPath) { components = path.components }

    var path: FolderPath { FolderPath(components) }

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .budgetBridgeCase)
    }
}

extension UTType {
    /// Resources/Info.plist にも書いてある
    static let budgetBridgeCase = UTType(exportedAs: "com.shinyaoguri.BudgetBridge.case")
}

/// 段階と予算を変えるメニュー。右クリックと詳細の両方で使う
struct MoveMenu: View {
    @Environment(LedgerStore.self) private var store
    let card: Board.Card

    var body: some View {
        Menu("段階を変える") {
            ForEach(stages, id: \.path) { folder in
                Button(folder.stage.name) {
                    Task { await store.apply(Move(item: card.id, stage: folder.path)) }
                }
                .disabled(folder.path == card.id.parent)
            }
        }
        Menu("予算を変える") {
            ForEach(budgets, id: \.path) { budget in
                Button(title(of: budget)) {
                    Task {
                        await store.move(card.id, to: Board.Column.ID(card.item.stage), inBudget: budget.path)
                    }
                }
                .disabled(budget.path == card.budgetPath)
            }
        }
    }

    private var budgets: [Budget] { store.ledger?.budgets ?? [] }

    /// 同じ予算の、同じ流れの段階
    private var stages: [StageFolder] {
        let own = budgets.first { $0.path == card.budgetPath }?.stages ?? []
        return own.filter { $0.flow == card.item.flow }
            .sorted { ($0.stage.number, $0.stage.name) < ($1.stage.number, $1.stage.name) }
    }

    /// 年度が違うだけの同じ名前の予算を見分けられるようにする
    private func title(of budget: Budget) -> String {
        [budget.period, budget.name].compactMap(\.self).joined(separator: " / ")
    }
}

extension View {
    /// 案件を落とせる場所にする。落とせるときは縁を出す
    func caseDropTarget(cornerRadius: CGFloat = 10, move: @escaping (FolderPath) -> Void) -> some View {
        modifier(CaseDropTarget(cornerRadius: cornerRadius, move: move))
    }
}

private struct CaseDropTarget: ViewModifier {
    let cornerRadius: CGFloat
    let move: (FolderPath) -> Void
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if isTargeted {
                    RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(.tint, lineWidth: 2)
                }
            }
            .dropDestination(for: CaseReference.self) { items, _ in
                guard let item = items.first else { return false }
                move(item.path)
                return true
            } isTargeted: {
                isTargeted = $0
            }
    }
}
