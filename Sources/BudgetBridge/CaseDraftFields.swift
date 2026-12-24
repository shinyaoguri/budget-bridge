import BudgetBridgeCore
import SwiftUI

/// 案件の項目を打つ欄。編集と新しい案件の両方で使う
struct CaseDraftFields: View {
    @Environment(LedgerStore.self) private var store
    @Binding var draft: CaseDraft
    /// 書類から読めた値。欄の下に候補として並べる
    var proposal = DocumentProposal()
    var proposalLabel = "書類にある値"
    var choose: (DocumentProposal.Choice) -> Void = { _ in }
    /// Return を押したとき
    let submit: () -> Void

    var body: some View {
        TextField("件名", text: $draft.title, axis: .vertical).onSubmit(submit)
        TextField("日付", text: $draft.date, prompt: Text("例: 2026-12-22")).onSubmit(submit)
        CandidateButtons(
            label: proposalLabel, candidates: proposal.dates, title: \.display,
            isCurrent: { $0.date.text == draft.date }, choose: { choose(.date($0.date)) })
        TextField("金額", text: $draft.amount, prompt: Text("例: 12800円")).onSubmit(submit)
        if !draft.amountChoices.isEmpty {
            choices(draft.amountChoices, title: \.display) { draft.choose($0) }
        }
        CandidateButtons(
            label: proposalLabel, candidates: proposal.amounts, title: \.display,
            isCurrent: { $0.yen == draft.yen && $0.isApproximate == draft.isApproximate },
            choose: { choose(.amount($0)) })
        if let yen = draft.yen, draft.amount.contains(where: { $0 == "+" || $0 == "＋" }) {
            LabeledContent("合計", value: yen.yenText)
        }
        Toggle("約 (まだ確定していない)", isOn: $draft.isApproximate)
            .disabled(draft.amount.isEmpty)
        TextField("外貨", text: $draft.foreignAmount, prompt: Text("例: $120")).onSubmit(submit)
        if !draft.foreignChoices.isEmpty {
            choices(draft.foreignChoices, title: \.text) { draft.choose($0) }
        }
        CandidateButtons(
            label: proposalLabel, candidates: proposal.foreignAmounts, title: \.text,
            isCurrent: { $0.text == draft.foreignAmount }, choose: { choose(.foreignAmount($0)) })
        TextField("ラベル", text: $draft.labels, prompt: Text("空白で区切る")).onSubmit(submit)
        if let labels = store.ledger?.labels, !labels.isEmpty {
            Menu("既存のラベルから選ぶ") {
                ForEach(labels, id: \.self) { label in
                    Toggle(
                        label,
                        isOn: Binding(
                            get: { draft.labelList.contains(label) },
                            set: { _ in draft.toggleLabel(label) }))
                }
            }
        }
        if draft.looksCopied {
            Toggle("複製ではない (名前から複製の印を外す)", isOn: $draft.isConfirmedNotCopy)
        }
    }

    /// 名前に書かれていて、どれか決められないもの
    private func choices<Choice: Hashable>(
        _ choices: [Choice], title: KeyPath<Choice, String>, choose: @escaping (Choice) -> Void
    ) -> some View {
        LabeledContent("名前にある金額") {
            HStack {
                ForEach(choices, id: \.self) { choice in
                    Button(choice[keyPath: title]) { choose(choice) }
                }
            }
        }
    }
}

/// 書類にある値。欄に入っているものしか無ければ出さない
struct CandidateButtons<Candidate: Hashable>: View {
    let label: String
    let candidates: [Candidate]
    let title: KeyPath<Candidate, String>
    let isCurrent: (Candidate) -> Bool
    let choose: (Candidate) -> Void

    var body: some View {
        if !candidates.allSatisfy(isCurrent) {
            let buttons = ForEach(candidates, id: \.self) { candidate in
                Button(candidate[keyPath: title]) { choose(candidate) }.disabled(isCurrent(candidate))
            }
            LabeledContent(label) {
                ViewThatFits(in: .horizontal) {
                    HStack { buttons }
                    VStack(alignment: .trailing) { buttons }
                }
                .controlSize(.small)
            }
        }
    }
}
