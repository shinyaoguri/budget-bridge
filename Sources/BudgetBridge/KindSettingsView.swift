import BudgetBridgeCore
import SwiftUI

extension EnvironmentValues {
    /// 支出の種別に選んだ色。`ContentView` が入れる
    @Entry var kindColors = KindColors()
}

extension KindEdit.Problem: InputProblem {
    var isUnfilled: Bool {
        switch self {
        case .notAdded: true
        case .unusableName, .duplicated: false
        case .color(_, let problem): problem.isUnfilled
        }
    }
}

/// 設定の「支出の種別」。一覧を変えると同時に、色も選ぶ。左で種別を選び、右でその色を決める
struct KindSettingsView: View {
    @Environment(LedgerStore.self) private var store
    @State private var submission = SheetSubmission()

    private var draft: SettingsDraft<KindEdit> { store.settings.kinds }

    var body: some View {
        if store.ledger == nil {
            SettingsUnavailable()
        } else {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        SettingsTargetPicker(
                            commonTitle: "どの予算でも使う一覧", target: draft.target,
                            isLocked: draft.isChanged || draft.isSaved, includesRoot: false
                        ) { store.settings.kinds.choose($0, in: $1) }
                        if let edit = draft.edit {
                            KindFields(
                                edit: Binding(
                                    get: { store.settings.kinds.edit ?? edit },
                                    set: { store.settings.kinds.edit = $0 }))
                        } else {
                            SettingsUnavailable()
                        }
                    }
                    .padding(20)
                    .disabled(submission.isRunning || draft.isSaved)
                }
                if let edit = draft.edit { footer(edit) }
            }
            .onChange(of: draft.edit) { submission.forgetRefusal() }
        }
    }

    private func footer(_ edit: KindEdit) -> some View {
        let outcome = Result { () throws(KindEdit.Problem) in try edit.check() }
        let canSave = draft.isChanged && (try? outcome.get()) != nil
        return SheetFooter(
            title: "見え方", submission: submission,
            revert: (draft.isChanged || draft.isSaved, revert), confirmLabel: "保存",
            canConfirm: canSave, confirm: save
        ) {
            InputOutcome(outcome: outcome) { _ in KindSample(edit: edit) }.frame(minHeight: 20)
        } notes: {
            ForEach(edit.losses, id: \.kind) { loss in
                Label(loss.message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            Text(destination(of: edit)).foregroundStyle(.secondary)
        } extraButtons: {
        }
    }

    private func destination(of edit: KindEdit) -> String {
        if edit.target == .common { return "一覧と色は、どの予算でも同じになります。別の一覧にした予算は、色だけが同じです" }
        return edit.isSeparate
            ? "一覧は、この予算だけで使います。色は、どの予算でも同じになります"
            : "どの予算でも使う一覧を、そのまま使います"
    }

    private func revert() {
        submission.reset()
        if let ledger = store.ledger { store.settings.kinds.load(in: ledger) }
    }

    private func save() {
        guard draft.isChanged, (try? draft.edit?.check()) != nil else { return }
        Task {
            let isDone = await submission.run(on: store) { () async throws(ChangeRefusal) in
                try await store.saveKindSettings()
                return []
            }
            if isDone { submission.reset() }
        }
    }
}

/// 種別の一覧と、選んだ種別の色
private struct KindFields: View {
    @Binding var edit: KindEdit

    var body: some View {
        if edit.target != .common {
            Toggle(
                "この予算だけ、別の一覧にする",
                isOn: Binding(get: { edit.isSeparate }, set: { edit.setSeparate($0) })
            )
            .toggleStyle(.checkbox)
        }
        HStack(alignment: .top, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                list
                addField
            }
            .frame(width: 190)
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("「\(edit.selected)」の色").lineLimit(1)
                    Spacer()
                    Button("標準の色に戻す") { edit.input.choose(nil) }
                        .disabled(edit.input == ColorInput(nil))
                }
                ColorInputFields(input: $edit.input)
            }
        }
        .disabled(!edit.isEditable)
    }

    private static let rowHeight: CGFloat = 26

    private var list: some View {
        List(
            selection: Binding<String?>(
                get: { edit.selected }, set: { if let kind = $0 { edit.selected = kind } })
        ) {
            ForEach(edit.kinds, id: \.self, content: row)
                .onMove { edit.kinds.move(fromOffsets: $0, toOffset: $1) }
        }
        .listStyle(.bordered)
        .environment(\.defaultMinListRowHeight, Self.rowHeight)
        .frame(height: Self.rowHeight * 7)
        .accessibilityLabel("種別の一覧")
    }

    private func row(_ kind: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(edit.shownColor(of: kind)).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(kind).lineLimit(1)
            Spacer(minLength: 0)
            Button("「\(kind)」を一覧から消す", systemImage: "minus.circle") { edit.remove(kind) }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .disabled(!edit.canRemove)
                .help(edit.canRemove || !edit.isEditable ? "一覧から消す" : "種別は 1 つ以上要ります")
        }
        .contextMenu {
            Button("上へ") { shift(kind, by: -1) }.disabled(edit.kinds.first == kind)
            Button("下へ") { shift(kind, by: 1) }.disabled(edit.kinds.last == kind)
        }
        // ドラッグできないときの並べ替え
        .accessibilityAction(named: "上へ") { shift(kind, by: -1) }
        .accessibilityAction(named: "下へ") { shift(kind, by: 1) }
    }

    private func shift(_ kind: String, by offset: Int) {
        guard let index = edit.kinds.firstIndex(of: kind), edit.kinds.indices.contains(index + offset)
        else { return }
        edit.kinds.swapAt(index, index + offset)
    }

    private var addField: some View {
        HStack(spacing: 6) {
            // 打っている間は保存のボタンを押せないので、Return は足すことだけに使われる
            TextField("足す種別", text: $edit.newName, prompt: Text("種別を足す"))
                .labelsHidden().textFieldStyle(.roundedBorder)
                .onSubmit { edit.add() }
            Button("種別を足す", systemImage: "plus") { edit.add() }
                .labelStyle(.iconOnly).disabled(!edit.canAdd)
        }
    }
}

extension KindEdit {
    fileprivate func shownColor(of kind: String) -> Color {
        ChartStyle.kind(at: kinds.firstIndex(of: kind) ?? 0, chosen: color(of: kind))
    }
}

/// 棒での見え方。隣どうしを見比べられるよう、すべての種別を同じ幅で並べる
private struct KindSample: View {
    let edit: KindEdit

    var body: some View {
        HStack(spacing: 1.5) {
            ForEach(edit.kinds, id: \.self) { Rectangle().fill(edit.shownColor(of: $0)) }
        }
        .frame(height: 10).clipShape(.capsule)
        .accessibilityHidden(true)
    }
}

extension KindEdit.Loss {
    var message: String { "「\(kind)」の付いた案件 \(count) 件は、種別なしになります。案件の名前は変わりません" }
}
