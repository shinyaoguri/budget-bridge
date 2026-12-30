import BudgetBridgeCore
import SwiftUI

/// 案件の項目を直す欄と、できあがる名前
struct CaseEditSections: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.amounts) private var amounts
    let edit: CaseEdit
    let close: () -> Void

    var body: some View {
        if edit.isMissing || edit.isRenamedElsewhere { Section { interruption } }
        Section {
            CaseDraftFields(
                draft: draftBinding, budget: card.budgetPath, proposal: edit.offers, proposalLabel: "書類では",
                choose: { choice in store.updateEdit(edit.id) { $0.choose(choice) } },
                chooseKind: { store.chooseKind($0, in: $1, for: edit.id) },
                chooseDay: { store.chooseDay($0, for: edit.id) }, submit: save
            )
            .disabled(edit.isSaving)
            readingNote.font(.callout).foregroundStyle(.secondary)
        } header: {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(warnings, id: \.self) {
                    Label($0, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .font(.callout)
        }
        if edit.isDirty { Section("保存後のフォルダ名") { result } }
        if let name = edit.tidiedName { Section("標準の形のフォルダ名") { tidying(to: name) } }
    }

    @ViewBuilder private var readingNote: some View {
        if edit.readings.isReading {
            Text("書類から値を読み取っています…")
        } else if edit.readings.isStarted {
            if edit.readings.proposal.isEmpty {
                Text("書類からは、金額や日付を読み取れませんでした")
            } else if edit.offers.isEmpty {
                Text("書類から読み取った値と、今の内容に違いはありません")
            } else {
                Text("書類から読み取った値です。違うことがあるので、保存する前に書類と見比べてください")
            }
        }
    }

    private var warnings: [String] { card.item.issues.map { amounts.hiding(in: $0.message) } }

    private var card: LocatedCase { edit.card }
    private var draft: CaseDraft { edit.draft }
    private var draftBinding: Binding<CaseDraft> {
        Binding(
            // 続けて打たれたときに前の入力を失わないよう、描いた時点ではなく今の内容を読む
            get: { store.edit.flatMap { $0.id == edit.id ? $0.draft : nil } ?? draft },
            set: { value in store.updateEdit(edit.id) { $0.draft = value } })
    }

    // MARK: 保存

    @ViewBuilder private var result: some View {
        switch Result(catching: { () throws(CaseDraftProblem) in try draft.folderName() }) {
        case .success(let name): Text(amounts.hiding(in: name)).textSelection(.enabled)
        case .failure(let problem):
            Label(
                problem.showsExample ? problem.message : amounts.hiding(in: problem.message),
                systemImage: "pencil.slash"
            )
            .foregroundStyle(.red)
        }
        HStack {
            if edit.isSaving { ProgressView().controlSize(.small) }
            Spacer()
            Button("元に戻す") { store.updateEdit(edit.id) { $0.discardDraft() } }
                .disabled(edit.isSaving || edit.isMissing || edit.isRenamedElsewhere)
            Button("保存", action: save)
                .buttonStyle(.borderedProminent)
                .disabled(edit.nameToSave == nil)
        }
    }

    private func save() { Task { await store.save() } }

    @ViewBuilder private func tidying(to name: String) -> some View {
        Text(amounts.hiding(in: name)).textSelection(.enabled)
        HStack {
            Text("内容は同じまま、書き方だけをそろえます").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button("整える") { Task { await store.tidy() } }
        }
    }

    // MARK: 編集中に、ほかで変わったとき

    @ViewBuilder private var interruption: some View {
        if edit.isMissing {
            Label(
                "編集中に、この案件が見つからなくなりました。ほかで動かされたか、まだ取得できていないのかもしれません。入力は残してあります",
                systemImage: "questionmark.folder.fill"
            )
            .foregroundStyle(.red)
            Button("入力を捨てて閉じる") {
                store.updateEdit(edit.id) { $0.discardAll() }
                close()
            }
        } else {
            Label("編集中に、ほかで次の名前に変わりました。入力は残してあります", systemImage: "person.2.fill")
                .foregroundStyle(.red)
            Text(amounts.hiding(in: card.folderName)).textSelection(.enabled)
            HStack {
                Button("入力を捨てる") { store.updateEdit(edit.id) { $0.discardDraft() } }
                Spacer()
                Button("入力した内容で続ける") { store.updateEdit(edit.id) { $0.keepDraft() } }
            }
        }
    }
}
