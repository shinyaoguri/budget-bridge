import BudgetBridgeCore
import SwiftUI

/// 取引を削除するかを確かめるボタン。カードの右クリックに出す
struct DeleteCaseMenuItem: View {
    @Environment(SheetPresenter.self) private var sheets
    let card: LocatedCase

    var body: some View {
        Button(role: .destructive) {
            sheets.confirmDeletion(of: card)
        } label: {
            Text(AttributedString.destructiveMenuTitle("削除…"))
        }
    }
}

/// 取引を削除するかを確かめるボタン。詳細に出す
struct DeleteCaseButton: View {
    @Environment(SheetPresenter.self) private var sheets
    let card: LocatedCase

    var body: some View {
        Button("取引を削除…", role: .destructive) { sheets.confirmDeletion(of: card) }
            .help("取引のフォルダを、中の書類やメモごとゴミ箱へ移します")
    }
}

/// 取引をゴミ箱へ移す前の警告。検索の結果から開いた詳細でも出すので、カンバンの外側に付ける
struct CaseDeletionAlert: ViewModifier {
    @Environment(LedgerStore.self) private var store
    @Environment(SheetPresenter.self) private var sheets
    @Environment(\.amounts) private var amounts

    func body(content: Content) -> some View {
        content.alert(
            warning?.title ?? "",
            isPresented: Binding(
                get: { sheets.caseToDelete != nil }, set: { if !$0 { sheets.closeDeletion() } }),
            presenting: sheets.caseToDelete
        ) { card in
            Button("ゴミ箱に入れる", role: .destructive) { Task { await store.delete(card) } }
            // 既定のボタンにすると、Esc で閉じられなくなる。このままでも Return では消えない
            Button("キャンセル", role: .cancel) {}
        } message: { _ in
            Text(warning?.message ?? "")
        }
    }

    private var warning: CaseDeletionWarning? {
        guard let card = sheets.caseToDelete else { return nil }
        let opened = store.openedCase
        return CaseDeletionWarning(
            card, in: store.ledger ?? Ledger(),
            hasUnsavedInput: opened?.card.id == card.id && opened?.hasUnsavedInput == true, amounts)
    }
}
