import BudgetBridgeCore
import Foundation
import Observation

/// 管理するフォルダごとに Mac に残す、見た目の好み。残額に関わらないので、フォルダには残さない
///
/// 別のフォルダを選んだら作り直す。値ごとに画面へ知らせるために、`struct` にはしない
@MainActor @Observable final class RootPreferences {
    /// 左の一覧で畳んでいるまとまり
    private(set) var collapsedPeriods: Set<FolderPath>
    /// カンバンで畳んでいる列
    private(set) var foldedColumns: Set<Board.Column.ID>
    /// 人が並べ替えた、予算の順番
    private(set) var budgetOrder: BudgetOrder
    @ObservationIgnored private let storage: Storage

    /// - Parameter root: まだ選んでいなければ `nil`。何も覚えない
    init(root: URL?, defaults: UserDefaults) {
        let storage = Storage(root: root?.path, defaults: defaults)
        self.storage = storage
        collapsedPeriods = Set(storage.list(of: [String].self, for: .collapsedPeriods).map { FolderPath($0) })
        foldedColumns = Set(
            storage.list(of: String.self, for: .foldedColumns).map(Board.Column.ID.init(name:)))
        budgetOrder = BudgetOrder(storage.list(of: [String].self, for: .budgetOrder).map { FolderPath($0) })
    }

    func setCollapsed(_ isCollapsed: Bool, period: FolderPath) {
        guard storage.canSave, collapsedPeriods.contains(period) != isCollapsed else { return }
        if isCollapsed { collapsedPeriods.insert(period) } else { collapsedPeriods.remove(period) }
        storage.save(collapsedPeriods.map(\.components), for: .collapsedPeriods)
    }

    func setFolded(_ isFolded: Bool, column: Board.Column.ID) {
        guard storage.canSave, foldedColumns.contains(column) != isFolded else { return }
        if isFolded { foldedColumns.insert(column) } else { foldedColumns.remove(column) }
        storage.save(foldedColumns.map(\.name), for: .foldedColumns)
    }

    func setOrder(_ order: BudgetOrder) {
        guard storage.canSave, order != budgetOrder else { return }
        budgetOrder = order
        storage.save(order.paths.map(\.components), for: .budgetOrder)
    }

    /// 改名されたまとまりと予算を追う
    func relocate(by renames: [FolderRename]) {
        for period in collapsedPeriods {
            let new = period.relocated(by: renames)
            guard new != period else { continue }
            setCollapsed(false, period: period)
            setCollapsed(true, period: new)
        }
        var order = budgetOrder
        order.relocate(by: renames)
        setOrder(order)
    }
}

/// 設定の読み書き。キーごとに、ルートの場所から一覧を引く辞書を置く
private struct Storage {
    /// 配ったアプリが書いた設定を読むので、変えない
    enum Key: String {
        case collapsedPeriods, foldedColumns, budgetOrder
    }

    let root: String?
    let defaults: UserDefaults

    var canSave: Bool { root != nil }

    func list<Element>(of _: Element.Type, for key: Key) -> [Element] {
        guard let root else { return [] }
        return defaults.dictionary(forKey: key.rawValue)?[root] as? [Element] ?? []
    }

    /// 空なら、ルートごと消す
    func save(_ list: [some Any], for key: Key) {
        guard let root else { return }
        var saved = defaults.dictionary(forKey: key.rawValue) ?? [:]
        saved[root] = list.isEmpty ? nil : list
        defaults.set(saved, forKey: key.rawValue)
    }
}
