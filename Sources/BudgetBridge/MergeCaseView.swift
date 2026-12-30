import BudgetBridgeCore
import SwiftUI

/// 案件をまとめる先を選ぶシートを開くボタン。カードの右クリックと詳細に出す
struct MergeCaseButton: View {
    @Environment(SheetPresenter.self) private var sheets
    let card: LocatedCase

    var body: some View {
        Button("ほかの案件へまとめる…") { sheets.merge(card) }
            .help("中の書類とメモを、すでにある別の案件へ移して 1 つにします")
    }
}

/// 案件の中身をまとめる先を選び、違いを確かめるシート。「まとめる」を押すまで、フォルダは変えない
struct MergeCaseView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.amounts) private var amounts
    @State var merge: CaseMerge
    @State private var submission = SheetSubmission()

    private var destination: Result<LocatedCase, CaseMergeProblem> {
        Result { () throws(CaseMergeProblem) in try merge.destination() }
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Text("「\(amounts.hiding(in: merge.source.folderName))」をまとめる先").font(.headline)
                TextField("まとめる先を探す", text: $merge.query, prompt: Text("件名・金額・日付などで探す"))
                    .textFieldStyle(.roundedBorder).labelsHidden()
                candidates
                if let target = try? destination.get() {
                    MergeComparison(source: merge.source, target: target)
                }
            }
            .padding(20)
            .disabled(submission.isRunning)
            SheetFooter(
                title: "まとめると", submission: submission, confirmLabel: "まとめる",
                canConfirm: (try? destination.get()) != nil, confirm: submit
            ) {
                if submission.isRunning {
                    Text("まとめています…").foregroundStyle(.secondary)
                } else {
                    InputOutcome(outcome: destination) { target in
                        Text(
                            "書類とメモを「\(amounts.hiding(in: target.folderName))」へ移し、元の案件をゴミ箱へ移します。まとめる先の名前は変わりません。⌘Z で戻せます"
                        )
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            } notes: {
                Text("同じ中身の書類は 1 つにします。名前だけが同じなら、番号を付けます").foregroundStyle(.secondary)
            } extraButtons: {
            }
        }
        .frame(width: 560, height: 620)
        // 選んでいる間に、案件が動かされるか無くなることがある
        .onChange(of: store.ledger) {
            if !submission.isRunning, let ledger = store.ledger { merge.follow(ledger) }
        }
        .onChange(of: merge.target) { submission.forgetRefusal() }
    }

    @ViewBuilder private var candidates: some View {
        let found = merge.candidates
        if found.isEmpty {
            Text(CaseQuery(merge.query) == nil ? "ほかに案件がありません" : "案件が見つかりません")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List(found, selection: $merge.target) { CandidateRow(found: $0) }
                .clipShape(.rect(cornerRadius: Look.controlRadius))
        }
    }

    private func submit() {
        guard let target = try? destination.get() else { return }
        Task {
            let isDone = await submission.run(on: store) { () async throws(ChangeRefusal) in
                try await store.merge(merge.source.id, into: target.id)
            }
            if isDone { dismiss() }
        }
    }
}

private struct CandidateRow: View {
    @Environment(\.amounts) private var amounts
    let found: FoundCase

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(found.name.title.isEmpty ? "件名なし" : amounts.hiding(in: found.name.title)).lineLimit(2)
                HStack(spacing: 4) {
                    BudgetDot(budget: found.card.budgetPath)
                    Text("\(amounts.hiding(in: found.card.place))  \(found.stageText)").font(.caption)
                        .foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 2) {
                Text(found.amountText(amounts))
                Text(found.name.date?.text ?? "日付なし").font(.caption).foregroundStyle(.secondary)
            }
            .monospacedDigit()
        }
        .padding(.vertical, 3)
    }
}

/// 2 つの案件の、名前に書いてある値の違い
private struct MergeComparison: View {
    @Environment(\.amounts) private var amounts
    let source: LocatedCase
    let target: LocatedCase

    var body: some View {
        let differing = target.item.name.fieldsDiffering(from: source.item.name)
        VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 4) {
                GridRow {
                    Text("")
                    Text("まとめる案件")
                    Text("まとめる先")
                }
                .font(.caption).foregroundStyle(.secondary)
                ForEach(CaseName.MergedField.allCases, id: \.self) { field in
                    GridRow {
                        Text(field.title).foregroundStyle(.secondary)
                        Text(field.text(of: source.item.name, amounts))
                        HStack(spacing: 6) {
                            Text(field.text(of: target.item.name, amounts))
                            if differing.contains(field) {
                                Text("違います").font(.caption).foregroundStyle(.orange)
                            }
                        }
                    }
                }
            }
            if !differing.isEmpty {
                Label(
                    "残るのは、まとめる先の値だけです。要るものは、まとめた後に、まとめる先の内容を直してください",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.callout).foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// 案件を別の案件に重ねて落としたときの確認
struct OverlapAlert: ViewModifier {
    @Environment(LedgerStore.self) private var store
    @Environment(SheetPresenter.self) private var sheets
    @Environment(\.amounts) private var amounts

    func body(content: Content) -> some View {
        content.alert(
            sheets.overlap?.title(amounts) ?? "",
            isPresented: Binding(get: { sheets.overlap != nil }, set: { if !$0 { sheets.closeOverlap() } }),
            presenting: sheets.overlap
        ) { overlap in
            Button("まとめる") { Task { await store.merge(overlap) } }
            // 列へ移すつもりで、カードの上に落としたときのため
            if let stage = overlap.otherStage {
                Button("「\(stage.name)」へ移すだけ") {
                    Task { await store.move(overlap.source.id, to: stage) }
                }
            }
            Button("キャンセル", role: .cancel) {}
        } message: { overlap in
            Text(overlap.message(amounts))
        }
    }
}
