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

/// 支出の種別を足す・消す・並べ替えると同時に、その色も選ぶシート。左で種別を選び、右でその色を決める
struct KindsView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var edit: KindEdit
    @State private var submission = SheetSubmission()

    private var outcome: Result<Void, KindEdit.Problem> {
        Result { () throws(KindEdit.Problem) in try edit.check() }
    }

    private var canConfirm: Bool { (try? outcome.get()) != nil }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Text("支出の種別").font(.headline)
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
                if edit.canSeparate {
                    Toggle(
                        "「\(edit.budgetName)」だけ、別の一覧にする",
                        isOn: Binding(get: { edit.isSeparate }, set: { edit.setSeparate($0) })
                    )
                    .toggleStyle(.checkbox).lineLimit(1)
                }
            }
            .padding(20)
            .disabled(submission.isRunning)
            SheetFooter(
                title: "見え方", submission: submission, confirmLabel: "決定", canConfirm: canConfirm,
                confirm: confirm
            ) {
                InputOutcome(outcome: outcome) { _ in sample }.frame(minHeight: 20)
            } notes: {
                ForEach(edit.losses, id: \.kind) { loss in
                    Label(loss.message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                Text(destination).foregroundStyle(.secondary)
            } extraButtons: {
            }
        }
        .frame(width: 640)
        .onChange(of: edit) { submission.forgetRefusal() }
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
            Circle().fill(color(of: kind)).frame(width: 10, height: 10).accessibilityHidden(true)
            Text(kind).lineLimit(1)
            Spacer(minLength: 0)
            Button("「\(kind)」を一覧から消す", systemImage: "minus.circle") { edit.remove(kind) }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .disabled(!edit.canRemove)
                .help(edit.canRemove ? "一覧から消す" : "種別は 1 つ以上要ります")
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
            // 打っている間は決定のボタンを押せないので、Return は足すことだけに使われる
            TextField("足す種別", text: $edit.newName, prompt: Text("種別を足す"))
                .labelsHidden().textFieldStyle(.roundedBorder)
                .onSubmit { edit.add() }
            Button("種別を足す", systemImage: "plus") { edit.add() }
                .labelStyle(.iconOnly).disabled(!edit.canAdd)
        }
    }

    private var destination: String {
        edit.isSeparate
            ? "一覧は、この予算だけで使います。色は、どの予算でも同じになります"
            : "一覧と色は、どの予算でも同じになります。別の一覧にした予算は、色だけが同じです"
    }

    private func color(of kind: String) -> Color {
        ChartStyle.kind(at: edit.kinds.firstIndex(of: kind) ?? 0, chosen: edit.color(of: kind))
    }

    /// 棒での見え方。隣どうしを見比べられるよう、すべての種別を同じ幅で並べる
    private var sample: some View {
        HStack(spacing: 1.5) {
            ForEach(edit.kinds, id: \.self) { Rectangle().fill(color(of: $0)) }
        }
        .frame(height: 10).clipShape(.capsule)
        .accessibilityHidden(true)
    }

    private func confirm() {
        guard canConfirm else { return }
        Task {
            let isDone = await submission.run(on: store) { () async throws(ChangeRefusal) in
                try await store.save(edit)
                return []
            }
            if isDone { dismiss() }
        }
    }
}

extension KindEdit.Loss {
    var message: String { "「\(kind)」の付いた案件 \(count) 件は、種別なしになります。案件の名前は変わりません" }
}
