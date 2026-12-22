import BudgetBridgeCore
import SwiftUI

/// 新しい案件の内容を打つシート。閉じるまで、フォルダは変えない
struct NewCaseView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var new: NewCase
    /// 作った先の予算を受け取る
    let created: (FolderPath) -> Void
    @State private var isCreating = false
    /// 作ろうとして、できなかった理由
    @State private var failure: String?

    private var ledger: Ledger { store.ledger ?? Ledger() }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("新しい案件") {
                    CaseDraftFields(draft: $new.draft, submit: create)
                }
                Section {
                    Picker("予算", selection: budget) {
                        if new.budget == nil { Text("選んでください").tag(FolderPath?.none) }
                        ForEach(ledger.budgets, id: \.path) { budget in
                            Text(budget.title).tag(Optional(budget.path))
                        }
                    }
                    Picker("段階", selection: stage) {
                        if new.stage == nil { Text("選んでください").tag(FolderPath?.none) }
                        ForEach(stages, id: \.path) { folder in
                            Text(
                                [folder.flow, folder.stage.name].compactMap(\.self).joined(separator: " / ")
                            )
                            .tag(Optional(folder.path))
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .disabled(isCreating)
            Divider()
            // 名前と、作れない理由は、入力欄を送っても隠れないようにする
            VStack(alignment: .leading, spacing: 8) {
                Text("できあがるフォルダ名").font(.headline)
                result
                templateNote.font(.callout)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.horizontal, .top], 20)
            HStack {
                if isCreating { ProgressView().controlSize(.small) }
                Spacer()
                Button("キャンセル", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("作る", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(isCreating || new.problem(in: ledger) != nil)
            }
            .padding(16)
        }
        .frame(width: 480, height: 620)
        .onChange(of: new.draft) { failure = nil }
        .task { await store.readTemplate() }
    }

    @ViewBuilder private var result: some View {
        switch Result(catching: { () throws(NewCaseProblem) in try new.destination(in: ledger) }) {
        case .success(let path):
            Text(path.name ?? "").textSelection(.enabled)
        case .failure(let problem) where problem.isUnfilled:
            // まだ入れていないだけなので、間違いのようには見せない
            Text(problem.message).foregroundStyle(.secondary)
        case .failure(let problem):
            Label(problem.message, systemImage: "pencil.slash").foregroundStyle(.red)
        }
        if let title = new.suggestedTitle(in: ledger) {
            Button("件名を「\(title)」にする") { new.draft.title = title }
        }
        if let failure { Label(failure, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
    }

    @ViewBuilder private var templateNote: some View {
        switch store.template {
        case .none: EmptyView()
        case .loading: Text("メモのひな形を確かめています…").foregroundStyle(.secondary)
        case .ready: Text("「\(Memo.templateFileName)」の内容をメモに入れます").foregroundStyle(.secondary)
        case .failed:
            Label("メモのひな形を読めないので、メモなしで作ります", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }

    /// 選んだ予算の段階。番号の順
    private var stages: [StageFolder] {
        (ledger.budgets.first { $0.path == new.budget }?.stages ?? [])
            .sorted {
                ($0.flow ?? "", $0.stage.number, $0.stage.name) < (
                    $1.flow ?? "", $1.stage.number, $1.stage.name
                )
            }
    }

    private var budget: Binding<FolderPath?> {
        Binding(get: { new.budget }, set: { if let path = $0 { new.choose(budget: path, in: ledger) } })
    }

    private var stage: Binding<FolderPath?> {
        Binding(
            get: { new.stage },
            set: { path in
                if let folder = stages.first(where: { $0.path == path }) { new.choose(stage: folder) }
            })
    }

    private func create() {
        guard !isCreating, new.problem(in: ledger) == nil, let budget = new.budget else { return }
        isCreating = true
        failure = nil
        Task {
            if await store.create(new) {
                created(budget)
                dismiss()
            } else {
                // 帯はシートの後ろに隠れるので、ここに出す
                failure = store.problem
                store.problem = nil
                isCreating = false
            }
        }
    }
}
