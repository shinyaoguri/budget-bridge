import BudgetBridgeCore

/// 設定のウィンドウで見ている所と、保存していない入力。
/// ウィンドウを閉じても失わないよう、画面ではなく `LedgerStore` が持つ
struct SettingsState {
    enum Pane: Hashable { case documents, amounts, stages, kinds }

    var pane = Pane.documents
    var stages = SettingsDraft<StageEdit>()
    var kinds = SettingsDraft<KindEdit>()

    /// 保存していない入力のある所の名前。無ければ `nil`
    var unsavedName: String? {
        let names = [stages.isChanged ? "段階" : nil, kinds.isChanged ? "支出の種別" : nil].compactMap(\.self)
        return names.isEmpty ? nil : names.joined(separator: "と") + "の設定"
    }

    mutating func follow(_ ledger: Ledger, renames: [FolderRename]) {
        stages.follow(ledger, renames: renames)
        kinds.follow(ledger, renames: renames)
    }
}

extension LedgerStore {
    /// 設定の段階と種別で、この予算を選ぶ。保存していない入力がある所は、そのままにする
    func chooseInSettings(_ budget: FolderPath) {
        guard let ledger else { return }
        settings.pane = .stages
        settings.stages.choose(.budget(budget), in: ledger)
        // ルート自身が予算なら、予算だけの一覧は持てない
        settings.kinds.choose(budget.components.isEmpty ? .common : .budget(budget), in: ledger)
    }

    /// 設定の、保存していない入力をすべて捨てる
    func discardSettings() {
        guard let ledger else { return }
        if settings.stages.isChanged { settings.stages.load(in: ledger) }
        if settings.kinds.isChanged { settings.kinds.load(in: ledger) }
    }

    /// 設定の段階を保存すると変わるもの。1 行に 1 つ
    func changes(for edit: StageEdit) throws(BudgetProblem) -> [String] {
        guard edit.isChanged else { return [] }
        switch edit {
        case .newBudgets(let edit):
            return try edit.newFolderNames().map { ["新しい予算の段階: " + $0.joined(separator: "、")] } ?? []
        case .budget(let edit): return try plan(for: edit, in: ledger ?? Ledger()).lines
        }
    }

    func saveStageSettings() async throws(ChangeRefusal) {
        var hasWritten = true
        switch settings.stages.edit {
        case .newBudgets(let edit): hasWritten = try await save(edit)
        case .budget(let edit): try await save(edit)
        case nil: return
        }
        if let ledger { settings.stages.finishSaving(hasWritten: hasWritten, in: ledger) }
    }

    func saveKindSettings() async throws(ChangeRefusal) {
        guard let edit = settings.kinds.edit else { return }
        let hasWritten = try await save(edit)
        if let ledger { settings.kinds.finishSaving(hasWritten: hasWritten, in: ledger) }
    }
}
