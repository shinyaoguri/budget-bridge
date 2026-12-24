import BudgetBridgeCore
import SwiftUI

/// 予算の期間と、ラベル付きの日付の入力欄。予算を作る画面と変える画面で使う
struct ScheduleSection: View {
    @Binding var draft: ScheduleDraft
    /// 空の欄を補う年度
    let fiscalYear: FiscalYear?
    let submit: () -> Void
    @FocusState private var focused: ScheduleDraft.Row.ID?

    var body: some View {
        Section {
            TextField(BudgetSchedule.startName, text: $draft.start, prompt: prompt(fiscalYear?.span.start))
                .onSubmit(submit)
            TextField(BudgetSchedule.endName, text: $draft.end, prompt: prompt(fiscalYear?.span.end))
                .onSubmit(submit)
            ForEach($draft.rows) { $row in
                HStack(spacing: 8) {
                    TextField("ラベル", text: $row.label, prompt: Text("例: 発注の締切"))
                        .labelsHidden().multilineTextAlignment(.leading).focused($focused, equals: row.id)
                    TextField("日付", text: $row.date, prompt: Text("2027-01-31"))
                        .labelsHidden().multilineTextAlignment(.trailing).monospacedDigit().frame(width: 110)
                        .accessibilityLabel("\(row.label)の日付")
                    Button("\(row.label)を消す", systemImage: "minus.circle") {
                        draft.rows.removeAll { $0.id == row.id }
                    }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
                    .help("この日付を消す")
                }
                .onSubmit(submit)
            }
            Button("日付を足す", systemImage: "plus") {
                let row = ScheduleDraft.Row()
                draft.rows.append(row)
                // 行ができてからでないと、打ち始められない
                Task { focused = row.id }
            }
            .buttonStyle(.borderless)
        } header: {
            Text("期間と日付")
        } footer: {
            Text("開始と終了は、空なら年度の初めと終わりにします。締切や報告の日も、好きなラベルで足せます")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func prompt(_ day: CalendarDate?) -> Text { Text(day?.text ?? "例: 2027-01-31") }
}

extension ScheduleDraft.Change {
    /// 何が変わるか
    func text(fiscalYear: FiscalYear?) -> String {
        guard kind != .mark else {
            return switch (old, new) {
            case (let old?, let new?): "\(old) → \(new)"
            case (nil, let new?): "\(new) を足す"
            case (let old, nil): "\(old ?? label) を消す"
            }
        }
        let empty = fiscalYear == nil ? "なし" : kind == .start ? "年度の初め" : "年度末"
        return "\(label): \(old ?? empty) → \(new ?? empty)"
    }
}
