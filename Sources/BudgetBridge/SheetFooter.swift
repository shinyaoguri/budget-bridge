import BudgetBridgeCore
import SwiftUI

/// シートから頼まれた変更ができなかった理由。画面に出す文を持つ
struct ChangeRefusal: Error, Equatable {
    let message: String
}

/// シートで押した「作る」や「保存」の、進み具合と結果
///
/// 帯はシートの後ろに隠れるので、できなかった理由はここに持ち、帯には、できたときの知らせだけを渡す
@MainActor @Observable final class SheetSubmission {
    /// 行っている途中か。できた後も、シートを閉じるか `reset` を呼ぶまでは続いているとみなす
    private(set) var isRunning = false
    /// 行おうとして、できなかった理由
    private(set) var refusal: String?
    @ObservationIgnored private var hasRun = false

    /// 変更を行う
    ///
    /// - Parameter action: 行うこと。できたときに帯で知らせる文を返す
    /// - Returns: できたか。途中で重ねて呼ばれたら、何もせずに `false`
    func run(
        on store: LedgerStore, _ action: () async throws(ChangeRefusal) -> [String]
    ) async -> Bool {
        guard !isRunning else { return false }
        isRunning = true
        refusal = nil
        // 前の操作の知らせを消すのは、初めに 1 度だけにする。待つ間に終わった別の操作の理由と、続けて作った分の知らせは残す
        if !hasRun { store.clearNotices() }
        hasRun = true
        do {
            store.tell(try await action())
            return true
        } catch {
            refusal = error.message
            isRunning = false
            return false
        }
    }

    /// 入力が変わったので、前にできなかった理由を消す
    func forgetRefusal() { refusal = nil }

    /// 続けて、次の内容を打ち始める
    func reset() {
        isRunning = false
        refusal = nil
    }
}

/// 入力から分かる、まだ行えない理由
protocol InputProblem: Error {
    /// 間違いではなく、まだ入れていないだけか
    var isUnfilled: Bool { get }
    /// 文の中の金額が、書き方の例か。例は隠さない
    var showsExample: Bool { get }
    var message: String { get }
}

extension InputProblem {
    var showsExample: Bool { false }

    func message(_ amounts: AmountDisplay) -> String { showsExample ? message : amounts.hiding(in: message) }
}

/// 入力した内容で行えるか。行えるなら何ができるかを、行えないなら理由を出す
struct InputOutcome<Value, Problem: InputProblem, Ready: View>: View {
    @Environment(\.amounts) private var amounts
    let outcome: Result<Value, Problem>
    @ViewBuilder let ready: (Value) -> Ready

    var body: some View {
        switch outcome {
        case .success(let value): ready(value)
        case .failure(let problem) where problem.isUnfilled:
            // まだ入れていないだけなので、間違いのようには見せない
            Text(problem.message(amounts)).foregroundStyle(.secondary)
        case .failure(let problem):
            Label(problem.message(amounts), systemImage: "pencil.slash").foregroundStyle(.red)
        }
    }
}

/// シートの下半分。結果とボタンは、入力欄を送っても隠れないように、ここに置く
struct SheetFooter<Outcome: View, Notes: View, Extra: View>: View {
    @Environment(\.amounts) private var amounts
    @Environment(\.dismiss) private var dismiss
    let title: String
    let submission: SheetSubmission
    var cancelLabel = "キャンセル"
    var cancelHelp = ""
    /// ウィンドウの中で使うとき、閉じる代わりに入力を元に戻す。戻すものが無ければ `isEnabled` を `false` にする
    var revert: (isEnabled: Bool, action: () -> Void)?
    /// 確定のボタンの名前
    let confirmLabel: String
    let canConfirm: Bool
    let confirm: () -> Void
    @ViewBuilder let outcome: Outcome
    /// 結果の下に添える文
    @ViewBuilder let notes: Notes
    /// キャンセルと確定の間のボタン
    @ViewBuilder let extraButtons: Extra

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.headline)
                outcome
                if let refusal = submission.refusal {
                    Label(amounts.hiding(in: refusal), systemImage: "xmark.octagon.fill").foregroundStyle(
                        .red)
                }
                notes.font(.callout)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.horizontal, .top], 20)
            HStack {
                if submission.isRunning { ProgressView().controlSize(.small) }
                Spacer()
                if let revert {
                    // Esc の押し間違いで入力を失わないよう、キーは割り当てない
                    Button("元に戻す", action: revert.action)
                        .disabled(submission.isRunning || !revert.isEnabled)
                } else {
                    Button(cancelLabel, role: .cancel) { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .help(cancelHelp)
                        // 途中で閉じると、できなかった理由を見せられない
                        .disabled(submission.isRunning)
                }
                extraButtons
                Button(confirmLabel, action: confirm)
                    .keyboardShortcut(.defaultAction)
                    .disabled(submission.isRunning || !canConfirm)
            }
            .padding(16)
        }
        .interactiveDismissDisabled(submission.isRunning)
    }
}
