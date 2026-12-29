import BudgetBridgeCore
import SwiftUI

extension EnvironmentValues {
    /// 支出の種別に選んだ色。`ContentView` が入れる
    @Entry var kindColors = KindColors()
}

extension KindColorEdit.Problem: InputProblem {
    var isUnfilled: Bool { input.isUnfilled }
}

/// 支出の種別の色を選ぶシート。上で種別を選び、その色を予算の色と同じ欄で決める。決定を押すと、変えた分をまとめて書く
struct KindColorsView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var edit: KindColorEdit
    @State private var submission = SheetSubmission()

    private var changes: Result<[KindColorEdit.Change], KindColorEdit.Problem> {
        Result { () throws(KindColorEdit.Problem) in try edit.changes() }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("支出の種別の色").font(.headline)
                    Spacer()
                    Button("「\(edit.selected)」を標準の色に戻す") { edit.input.choose(nil) }
                        .lineLimit(1).disabled(edit.input == ColorInput(nil))
                }
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 96), spacing: 6, alignment: .leading)],
                    alignment: .leading, spacing: 6
                ) {
                    ForEach(edit.kinds, id: \.self) { kind in
                        KindChip(name: kind, color: color(of: kind), isSelected: kind == edit.selected) {
                            edit.selected = kind
                        }
                    }
                }
                ColorInputFields(input: $edit.input)
            }
            .padding(20)
            .disabled(submission.isRunning)
            SheetFooter(
                title: "見え方", submission: submission, confirmLabel: "決定",
                canConfirm: (try? changes.get()) != nil, confirm: confirm
            ) {
                InputOutcome(outcome: changes) { _ in sample }.frame(minHeight: 32)
            } notes: {
                Text("管理するフォルダの「\(Memo.fileName)」に書きます。どの予算でも、同じ種別は選んだ色になります")
                    .foregroundStyle(.secondary)
            } extraButtons: {
            }
        }
        .frame(width: 460)
        .onChange(of: edit) { submission.forgetRefusal() }
    }

    private func color(of kind: String) -> Color {
        ChartStyle.kind(at: edit.position(of: kind), chosen: edit.color(of: kind))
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
        guard (try? changes.get()) != nil else { return }
        Task {
            let isDone = await submission.run(on: store) { () async throws(ChangeRefusal) in
                try await store.save(edit)
                return []
            }
            if isDone { dismiss() }
        }
    }
}

/// 色を変える種別を選ぶボタン。今の色を付ける
private struct KindChip: View {
    let name: String
    let color: Color
    let isSelected: Bool
    let select: () -> Void

    var body: some View {
        Button(action: select) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 10, height: 10)
                Text(name).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(
                isSelected ? AnyShapeStyle(.primary.opacity(0.1)) : AnyShapeStyle(.clear),
                in: .rect(cornerRadius: Look.controlRadius)
            )
            .overlay {
                RoundedRectangle(cornerRadius: Look.controlRadius)
                    .strokeBorder(.primary.opacity(isSelected ? 0.6 : 0.15))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
