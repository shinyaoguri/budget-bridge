import BudgetBridgeCore
import Foundation
import SwiftUI

/// 新しい予算の内容を打つシート。閉じるまで、フォルダは変えない
struct NewBudgetView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.amounts) private var amounts
    @State var new: NewBudget
    /// 作った予算の位置を受け取る
    let created: (FolderPath) -> Void
    @State private var submission = SheetSubmission()
    /// まとまりの一覧と、それを下に開く欄の位置
    @State private var periods = PeriodList()
    @State private var periodFrame = CGRect.zero

    nonisolated private static let sheet = "newBudget"

    private var choices: [PeriodList.Choice] {
        (store.ledger ?? Ledger()).periodChoices(typed: new.period)
    }

    private var plan: Result<NewBudget.Plan, BudgetProblem> {
        Result { () throws(BudgetProblem) in try store.plan(for: new, in: store.ledger ?? Ledger()) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroller in form(scroller) }
                .disabled(submission.isRunning)
            SheetFooter(
                title: "できあがるフォルダ", submission: submission, confirmLabel: "作る",
                canConfirm: (try? plan.get()) != nil, confirm: create
            ) {
                InputOutcome(outcome: plan) { plan in
                    Text(
                        "\(amounts.hiding(in: plan.budget.description)) の中に、段階 \(plan.stages.count) 個"
                            + (plan.memo == nil ? "" : "と、日付を書いた「\(Memo.fileName)」")
                    ).textSelection(.enabled)
                }
            } notes: {
                if new.amount.isEmpty { Text("金額が無いので、残額は計算しません").foregroundStyle(.secondary) }
            } extraButtons: {
            }
        }
        .frame(width: 480, height: 720)
        .overlay(alignment: .topLeading) {
            if periods.isOpen, !choices.isEmpty, !submission.isRunning { periodList }
        }
        .coordinateSpace(.named(Self.sheet))
        .onChange(of: [new.name, new.amount, new.period]) { submission.forgetRefusal() }
        .onChange(of: new.stages) { submission.forgetRefusal() }
        .onChange(of: new.schedule) { submission.forgetRefusal() }
    }

    private func form(_ scroller: ScrollViewProxy) -> some View {
        Form {
            Section("新しい予算") {
                TextField("予算の名前", text: $new.name, prompt: Text("例: 科研費A")).onSubmit(create)
                ConcealedField("金額", shown: amounts.field(new.amount), of: new.amount) {
                    TextField("金額", text: $new.amount, prompt: Text("例: 120万円")).onSubmit(create)
                }
                PeriodField(period: $new.period, list: $periods, choices: choices, submit: create)
                    .onGeometryChange(for: CGRect.self) {
                        $0.frame(in: .named(Self.sheet))
                    } action: {
                        periodFrame = $0
                    }
            }
            ScheduleSection(
                draft: $new.schedule, fiscalYear: FiscalYear(periodName: new.period), submit: create)
            Section {
                StageList(
                    stages: $new.stages,
                    candidates: StageCandidates(
                        in: store.ledger ?? Ledger(), like: store.selectedBudget?.path),
                    scroller: scroller)
            } header: {
                StageListHeader(title: "段階")
            } footer: {
                if new.stages.contains(where: { $0.branch != nil }) {
                    Text("枝の違う段階は、どれか 1 つの枝だけを通ります。次の「―」の段階で合流します")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    /// フォームの中に置くと行の枠で切れるので、シート全体に重ねる。外を押せば閉じる
    private var periodList: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.contentShape(.rect).onTapGesture { periods.close() }
            PeriodListView(
                choices: choices, current: new.period, highlighted: periods.highlighted,
                maxWidth: periodFrame.width
            ) {
                new.period = $0.name
                periods.close()
            }
            // 打った文字と同じく、欄の右端に揃える
            .frame(width: periodFrame.width, alignment: .trailing)
            .offset(x: periodFrame.minX, y: periodFrame.maxY + 6)
        }
    }

    private func create() {
        guard (try? plan.get()) != nil else { return }
        Task {
            let isDone = await submission.run(on: store) { () async throws(ChangeRefusal) in
                created(try await store.create(new))
                return []
            }
            if isDone { dismiss() }
        }
    }
}

extension CalendarDate {
    /// この Mac の時刻での今日
    static var today: CalendarDate {
        let now = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: .now)
        // 2000〜2099 年の外では作れない。年度の初期値と日数の目安に使うだけなので、近い年で補う
        return CalendarDate(year: now.year ?? 2026, month: now.month ?? 4, day: now.day ?? 1)
            ?? CalendarDate(year: 2099, month: 4, day: 1)!
    }
}
