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
    private(set) var foldedColumns: Set<StageName>
    /// 人が並べ替えた、予算の順番
    private(set) var budgetOrder: BudgetOrder
    /// 人が付けた、予算の色
    private(set) var budgetColors: BudgetColors
    @ObservationIgnored private let storage: Storage

    /// - Parameter root: まだ選んでいなければ `nil`。何も覚えない
    init(root: URL?, defaults: UserDefaults) {
        let storage = Storage(root: root?.path, defaults: defaults)
        self.storage = storage
        collapsedPeriods = Set(storage.list(of: [String].self, for: .collapsedPeriods).map { FolderPath($0) })
        foldedColumns = Set(
            storage.list(of: String.self, for: .foldedColumns).map(StageName.init(name:)))
        budgetOrder = BudgetOrder(storage.list(of: [String].self, for: .budgetOrder).map { FolderPath($0) })
        budgetColors = BudgetColors(
            Dictionary(
                storage.list(of: [String: Any].self, for: .budgetColors).compactMap(Self.color)
            ) { first, _ in first })
    }

    /// 読めない色は、付けていないものとして扱う
    private static func color(_ saved: [String: Any]) -> (FolderPath, BudgetColor)? {
        guard let path = saved["path"] as? [String], let code = saved["color"] as? String,
            let color = BudgetColor(code: code)
        else { return nil }
        return (FolderPath(path), color)
    }

    func setCollapsed(_ isCollapsed: Bool, period: FolderPath) {
        guard storage.canSave, collapsedPeriods.contains(period) != isCollapsed else { return }
        if isCollapsed { collapsedPeriods.insert(period) } else { collapsedPeriods.remove(period) }
        storage.save(collapsedPeriods.map(\.components), for: .collapsedPeriods)
    }

    func setFolded(_ isFolded: Bool, column: StageName) {
        guard storage.canSave, foldedColumns.contains(column) != isFolded else { return }
        if isFolded { foldedColumns.insert(column) } else { foldedColumns.remove(column) }
        storage.save(foldedColumns.map(\.name), for: .foldedColumns)
    }

    func setOrder(_ order: BudgetOrder) {
        guard storage.canSave, order != budgetOrder else { return }
        budgetOrder = order
        storage.save(order.paths.map(\.components), for: .budgetOrder)
    }

    func setColors(_ colors: BudgetColors) {
        guard storage.canSave, colors != budgetColors else { return }
        budgetColors = colors
        storage.save(
            colors.colors.map { ["path": $0.key.components, "color": $0.value.code] as [String: Any] },
            for: .budgetColors)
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
        var colors = budgetColors
        colors.relocate(by: renames)
        setColors(colors)
    }
}

/// 設定の読み書き。キーごとに、ルートの場所から一覧を引く辞書を置く
private struct Storage {
    /// 配ったアプリが書いた設定を読むので、変えない
    enum Key: String {
        case collapsedPeriods, foldedColumns, budgetOrder, budgetColors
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
