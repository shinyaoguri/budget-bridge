import BudgetBridgeCore
import SwiftUI

/// 案件の項目を直す欄と、できあがる名前
struct CaseEditSections: View {
    @Environment(LedgerStore.self) private var store
    let edit: CaseEdit
    let close: () -> Void

    var body: some View {
        if edit.isMissing || edit.isRenamedElsewhere { Section { interruption } }
        Section {
            fields.disabled(edit.isSaving)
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

    private var warnings: [String] {
        card.item.issues.map(\.message) + (card.item.isMissingDate ? [Review.Reason.missingDate.message] : [])
    }

    private var card: Board.Card { edit.card }
    private var draft: CaseDraft { edit.draft }

    // MARK: 入力

    @ViewBuilder private var fields: some View {
        TextField("件名", text: text(\.title), axis: .vertical).onSubmit(save)
        TextField("日付", text: text(\.date), prompt: Text("例: 2026-12-22")).onSubmit(save)
        TextField("金額", text: text(\.amount), prompt: Text("例: 12800円")).onSubmit(save)
        if !draft.amountChoices.isEmpty {
            choices(draft.amountChoices, title: \.display) { $0.choose($1) }
        }
        if let yen = draft.yen, draft.amount.contains(where: { $0 == "+" || $0 == "＋" }) {
            LabeledContent("合計", value: yen.yenText)
        }
        Toggle("約 (まだ確定していない)", isOn: binding(\.isApproximate))
            .disabled(draft.amount.isEmpty)
        TextField("外貨", text: text(\.foreignAmount), prompt: Text("例: $120")).onSubmit(save)
        if !draft.foreignChoices.isEmpty {
            choices(draft.foreignChoices, title: \.text) { $0.choose($1) }
        }
        TextField("ラベル", text: text(\.labels), prompt: Text("空白で区切る")).onSubmit(save)
        if let labels = store.ledger?.labels, !labels.isEmpty {
            Menu("既存のラベルから選ぶ") {
                ForEach(labels, id: \.self) { label in
                    Toggle(
                        label,
                        isOn: Binding(
                            get: { draft.labelList.contains(label) },
                            set: { _ in change { $0.toggleLabel(label) } }))
                }
            }
        }
        if draft.looksCopied {
            Toggle("複製ではない (名前から複製の印を外す)", isOn: binding(\.isConfirmedNotCopy))
        }
    }

    /// 名前に書かれていて、どれか決められないもの
    private func choices<Choice: Hashable>(
        _ choices: [Choice], title: KeyPath<Choice, String>,
        choose: @escaping (inout CaseDraft, Choice) -> Void
    ) -> some View {
        LabeledContent("名前にある金額") {
            HStack {
                ForEach(choices, id: \.self) { choice in
                    Button(choice[keyPath: title]) { change { choose(&$0, choice) } }
                }
            }
        }
    }

    private func change(_ body: (inout CaseDraft) -> Void) {
        store.updateEdit(edit.id) { body(&$0.draft) }
    }

    private func binding<Value>(_ field: WritableKeyPath<CaseDraft, Value>) -> Binding<Value> {
        Binding(get: { draft[keyPath: field] }, set: { value in change { $0[keyPath: field] = value } })
    }

    private func text(_ field: WritableKeyPath<CaseDraft, String>) -> Binding<String> { binding(field) }

    // MARK: 保存

    @ViewBuilder private var result: some View {
        switch Result(catching: { () throws(CaseDraftProblem) in try draft.folderName() }) {
        case .success(let name): Text(name).textSelection(.enabled)
        case .failure(let problem): Label(problem.message, systemImage: "pencil.slash").foregroundStyle(.red)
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
        Text(name).textSelection(.enabled)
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
                store.updateEdit(edit.id) { $0.discardDraft() }
                close()
            }
        } else {
            Label("編集中に、ほかで次の名前に変わりました。入力は残してあります", systemImage: "person.2.fill")
                .foregroundStyle(.red)
            Text(card.folderName).textSelection(.enabled)
            HStack {
                Button("入力を捨てる") { store.updateEdit(edit.id) { $0.discardDraft() } }
                Spacer()
                Button("入力した内容で続ける") { store.updateEdit(edit.id) { $0.keepDraft() } }
            }
        }
    }
}
