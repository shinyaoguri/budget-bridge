import BudgetBridgeCore
import SwiftUI

/// 取引の項目を打つ欄。編集と新しい取引の両方で使う
struct CaseDraftFields: View {
    @Environment(LedgerStore.self) private var store
    @Binding var draft: CaseDraft
    /// 取引を入れる予算。決まっていなければ `nil`
    let budget: FolderPath?
    /// 書類から読めた値。欄の下に候補として並べる
    var proposal = DocumentProposal()
    var proposalLabel = "書類にある値"
    var choose: (DocumentProposal.Choice) -> Void = { _ in }
    /// 種別を選んだときに、欄に入れる代わりに行うこと
    var chooseKind: ((String?, ExpenseKinds) -> Void)?
    /// カレンダーで日付を選んだときに、欄に入れる代わりに行うこと。消すなら `nil` を渡す
    var chooseDay: ((CalendarDate?) -> Void)?
    /// Return を押したとき
    let submit: () -> Void
    @Environment(\.amounts) private var amounts
    /// 隠している間に、押して見せている欄
    @State private var isAmountRevealed = false
    @State private var isForeignRevealed = false

    var body: some View {
        ConcealedField("件名", shown: amounts.hiding(in: draft.title), of: draft.title) {
            TextField("件名", text: $draft.title, axis: .vertical).onSubmit(submit)
        }
        DateField(
            text: $draft.date, day: draft.day,
            choose: { day in
                if let chooseDay { chooseDay(day) } else { draft.date = day?.text ?? "" }
            }, submit: submit)
        CandidateButtons(
            label: proposalLabel, candidates: proposal.dates, title: \.display,
            isCurrent: { $0.date.text == draft.date }, choose: { choose(.date($0.date)) })
        ConcealedField(
            "金額", shown: amounts.field(draft.amount), of: draft.amount, isRevealed: $isAmountRevealed
        ) {
            TextField("金額", text: $draft.amount, prompt: Text("例: 12800円")).onSubmit(submit)
        }
        if !draft.amountChoices.isEmpty {
            choices(
                draft.amountChoices, title: { AmountDisplay.shown.text($0) }, isRevealed: $isAmountRevealed,
                choose: { draft.choose($0) })
        }
        CandidateButtons(
            label: proposalLabel, candidates: proposal.amounts, title: { AmountDisplay.shown.text($0) },
            isCurrent: { $0.yen == draft.yen && $0.isApproximate == draft.isApproximate },
            isRevealed: $isAmountRevealed, choose: { choose(.amount($0)) })
        if let yen = draft.yen, draft.amount.contains(where: { $0 == "+" || $0 == "＋" }) {
            LabeledContent("合計", value: (isAmountRevealed ? .shown : amounts).text(yen))
        }
        ConcealedField(
            "外貨", shown: amounts.field(draft.foreignAmount), of: draft.foreignAmount,
            isRevealed: $isForeignRevealed
        ) {
            TextField("外貨", text: $draft.foreignAmount, prompt: Text("例: $120")).onSubmit(submit)
        }
        if !draft.foreignChoices.isEmpty {
            choices(draft.foreignChoices, title: \.text, isRevealed: $isForeignRevealed) { draft.choose($0) }
        }
        CandidateButtons(
            label: proposalLabel, candidates: proposal.foreignAmounts, title: \.text,
            isCurrent: { $0.text == draft.foreignAmount },
            isRevealed: $isForeignRevealed, choose: { choose(.foreignAmount($0)) })
        if let kinds {
            let current = kinds.found(in: draft.labelList)
            Picker(
                "種別",
                selection: Binding(
                    get: { current },
                    set: {
                        if let chooseKind {
                            chooseKind($0.first, kinds)
                        } else {
                            draft.setKind($0.first, in: kinds)
                        }
                    })
            ) {
                Text("なし").tag([String]())
                ForEach(kinds.names, id: \.self) { Text($0).tag([$0]) }
                // 選ぶまでは、付いているものを変えない
                if current.count > 1 { Text("\(current.joined(separator: "・")) (1 つに決めてください)").tag(current) }
            }
        }
        TextField("ラベル", text: $draft.labels, prompt: Text("空白で区切る")).onSubmit(submit)
        // 種別は、上の欄で 1 つだけ選ぶ
        let labels = (store.ledger?.labels ?? []).filter { kinds?.contains($0) != true }
        if !labels.isEmpty {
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

    private var kinds: ExpenseKinds? {
        budget.flatMap { store.ledger?.expenseKinds(of: $0) }
    }

    /// 名前に書かれていて、どれか決められないもの
    private func choices<Choice: Hashable>(
        _ choices: [Choice], title: @escaping (Choice) -> String, isRevealed: Binding<Bool>,
        choose: @escaping (Choice) -> Void
    ) -> some View {
        LabeledContent("名前にある金額") {
            if amounts == .hidden, !isRevealed.wrappedValue {
                RevealButton(isRevealed: isRevealed)
            } else {
                HStack {
                    ForEach(choices, id: \.self) { choice in
                        Button(title(choice)) { choose(choice) }
                    }
                }
            }
        }
    }
}

/// 書類にある値。欄に入っているものしか無ければ出さない
struct CandidateButtons<Candidate: Hashable>: View {
    @Environment(\.amounts) private var amounts
    let label: String
    let candidates: [Candidate]
    let title: (Candidate) -> String
    let isCurrent: (Candidate) -> Bool
    /// 金額の候補なら、隠している間も見せるか。金額でなければ `nil`
    var isRevealed: Binding<Bool>?
    let choose: (Candidate) -> Void

    var body: some View {
        if !candidates.allSatisfy(isCurrent) {
            let buttons = ForEach(candidates, id: \.self) { candidate in
                Button(title(candidate)) { choose(candidate) }.disabled(isCurrent(candidate))
            }
            LabeledContent(label) {
                if amounts == .hidden, let isRevealed, !isRevealed.wrappedValue {
                    // どれも同じ「****」では選べないので、まず見せる
                    RevealButton(isRevealed: isRevealed).controlSize(.small)
                } else {
                    ViewThatFits(in: .horizontal) {
                        HStack { buttons }
                        VStack(alignment: .trailing) { buttons }
                    }
                    .controlSize(.small)
                }
            }
        }
    }
}
