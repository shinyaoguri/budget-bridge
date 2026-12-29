import BudgetBridgeCore
import SwiftUI

/// 設定の「段階」。これから作る予算の初めの段階か、すでにある予算の段階のフォルダを変える
struct StageSettingsView: View {
    @Environment(LedgerStore.self) private var store
    @State private var submission = SheetSubmission()

    private var draft: SettingsDraft<StageEdit> { store.settings.stages }

    var body: some View {
        if store.ledger == nil {
            SettingsUnavailable()
        } else {
            VStack(spacing: 0) {
                ScrollViewReader { scroller in
                    Form {
                        Section {
                            SettingsTargetPicker(
                                commonTitle: "これから作る予算", target: draft.target, isLocked: isLocked
                            ) { store.settings.stages.choose($0, in: $1) }
                        } footer: {
                            Text(explanation).font(.caption).foregroundStyle(.secondary)
                        }
                        if let edit = draft.edit { stages(edit, scroller) } else { SettingsUnavailable() }
                    }
                    .formStyle(.grouped)
                    .disabled(submission.isRunning || draft.isSaved)
                }
                SheetFooter(
                    title: "変わるもの", submission: submission,
                    revert: (draft.isChanged || draft.isSaved, revert), confirmLabel: "保存",
                    canConfirm: canSave, confirm: save
                ) {
                    if submission.isRunning || draft.isSaved {
                        Text("保存しています…").foregroundStyle(.secondary)
                    } else {
                        InputOutcome(outcome: changes) { ChangeLines(lines: $0) }
                    }
                } notes: {
                } extraButtons: {
                }
            }
            .frame(height: 580)
            .onChange(of: draft.edit?.rows) { submission.forgetRefusal() }
        }
    }

    private var isLocked: Bool { draft.isChanged || draft.isSaved }

    private var explanation: String {
        draft.target == .common
            ? "予算を作るときに、初めに並ぶ段階です。すでにある予算の段階は変わりません"
            : "この予算の中の、段階のフォルダを変えます。ほかの予算の段階は変わりません"
    }

    private var changes: Result<[String], BudgetProblem> {
        Result { () throws(BudgetProblem) in try draft.edit.map(store.changes) ?? [] }
    }

    private var canSave: Bool { !draft.isSaved && (try? changes.get())?.isEmpty == false }

    @ViewBuilder private func stages(_ edit: StageEdit, _ scroller: ScrollViewProxy) -> some View {
        let ledger = store.ledger ?? Ledger()
        switch edit {
        case .newBudgets(let edit):
            Section {
                StageList(
                    stages: startingStages(edit), candidates: StageCandidates(in: ledger),
                    scroller: scroller)
                Button("標準の段階に戻す", systemImage: "arrow.uturn.backward") {
                    var new = edit
                    new.useStandard()
                    store.settings.stages.edit = .newBudgets(new)
                }
                .buttonStyle(.borderless).disabled(edit.isStandard)
            } header: {
                StageListHeader(title: "段階")
            }
        case .budget(let edit):
            let isFilled = { (stage: NewStage) in !edit.canRemove(stage, in: ledger) }
            ForEach(edit.flows) { flow in
                Section {
                    StageList(
                        stages: flowStages(flow, of: edit),
                        candidates: StageCandidates(in: ledger, like: edit.original.path),
                        scroller: scroller, isFilled: isFilled)
                } header: {
                    StageListHeader(title: flow.name.map { "段階 (\($0))" } ?? "段階")
                } footer: {
                    if flow.stages.contains(where: isFilled) {
                        Text("案件などが入っている段階は消せません。先に案件を移してください")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func startingStages(_ shown: StartingStagesEdit) -> Binding<[NewStage]> {
        Binding {
            if case .newBudgets(let edit) = store.settings.stages.edit { edit.stages } else { shown.stages }
        } set: { stages in
            guard case .newBudgets(var edit) = store.settings.stages.edit else { return }
            edit.stages = stages
            store.settings.stages.edit = .newBudgets(edit)
        }
    }

    private func flowStages(_ shown: BudgetEdit.Flow, of budget: BudgetEdit) -> Binding<[NewStage]> {
        Binding {
            guard case .budget(let edit) = store.settings.stages.edit, edit.id == budget.id else {
                return shown.stages
            }
            return edit.flows.first { $0.id == shown.id }?.stages ?? shown.stages
        } set: { stages in
            // 作り直した後に、前の行からの入力が届くことがある
            guard case .budget(var edit) = store.settings.stages.edit, edit.id == budget.id,
                let index = edit.flows.firstIndex(where: { $0.id == shown.id })
            else { return }
            edit.flows[index].stages = stages
            store.settings.stages.edit = .budget(edit)
        }
    }

    private func revert() {
        submission.reset()
        if let ledger = store.ledger { store.settings.stages.load(in: ledger) }
    }

    private func save() {
        guard canSave else { return }
        Task {
            let isDone = await submission.run(on: store) { () async throws(ChangeRefusal) in
                try await store.saveStageSettings()
                return []
            }
            if isDone { submission.reset() }
        }
    }
}
