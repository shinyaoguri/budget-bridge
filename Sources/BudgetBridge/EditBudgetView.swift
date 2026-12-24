import BudgetBridgeCore
import SwiftUI

/// 開いている、名前を変えるシート
enum FolderEdit: Identifiable {
    case budget(BudgetEdit)
    case period(PeriodRename)

    var id: AnyHashable {
        switch self {
        case .budget(let edit): edit.id
        case .period(let period): period.id
        }
    }
}

/// すでにある予算の名前・金額と、段階の名前を変えるシート。保存するまで、フォルダは変えない
struct EditBudgetView: View {
    @Environment(LedgerStore.self) private var store
    @State var edit: BudgetEdit

    private var plan: Result<BudgetEdit.Plan, BudgetProblem> {
        Result { () throws(BudgetProblem) in try store.plan(for: edit, in: store.ledger ?? Ledger()) }
    }

    var body: some View {
        FolderEditSheet(
            renames: plan.map(\.renames), input: [edit.name, edit.amount] + stageNames,
            save: { await store.save(edit) }
        ) { save in
            Section("予算") {
                TextField("予算の名前", text: $edit.name, prompt: Text("例: 科研費A")).onSubmit(save)
                TextField("金額", text: $edit.amount, prompt: Text("無ければ、残額は計算しません")).onSubmit(save)
            }
            ForEach($edit.flows) { $flow in
                Section(flow.name.map { "段階 (\($0))" } ?? "段階") {
                    ForEach($flow.stages) { $stage in
                        HStack(spacing: 8) {
                            // 空にしても、どの段階を直しているかが分かるように、元の名前を薄く残す
                            TextField(
                                "\(stage.folder?.stage.name ?? "段階")の名前", text: $stage.name,
                                prompt: Text(stage.folder?.stage.name ?? "段階の名前")
                            )
                            .labelsHidden().textFieldStyle(.plain).multilineTextAlignment(.leading)
                            .onSubmit(save)
                            if let branch = stage.branch { BranchMark(branch: branch) }
                        }
                    }
                }
            }
        }
        .frame(width: 480, height: 640)
    }

    private var stageNames: [String] { edit.flows.flatMap(\.stages).map(\.name) }
}

/// まとまりの名前を変えるシート
struct RenamePeriodView: View {
    @Environment(LedgerStore.self) private var store
    @State var period: PeriodRename

    private var plan: Result<[FolderRename], BudgetProblem> {
        Result { () throws(BudgetProblem) in
            try store.plan(for: period, in: store.ledger ?? Ledger()).map { [$0] } ?? []
        }
    }

    var body: some View {
        FolderEditSheet(renames: plan, input: [period.name], save: { await store.save(period) }) { save in
            Section("まとまり") {
                TextField("まとまりの名前", text: $period.name, prompt: Text("例: 2026年度")).onSubmit(save)
            }
        }
        .frame(width: 420, height: 260)
    }
}

/// 名前を変えるシートに共通の、変わるフォルダの一覧とボタン
private struct FolderEditSheet<Fields: View>: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let renames: Result<[FolderRename], BudgetProblem>
    /// 入力した文字。変わったら、前にできなかった理由を消す
    let input: [String]
    /// 保存できたか
    let save: () async -> Bool
    @ViewBuilder let fields: (_ save: @escaping () -> Void) -> Fields
    @State private var isSaving = false
    /// 保存しようとして、できなかった理由
    @State private var failure: String?

    private var canSave: Bool { !isSaving && (try? renames.get())?.isEmpty == false }

    var body: some View {
        VStack(spacing: 0) {
            Form { fields(submit) }
                .formStyle(.grouped)
                .disabled(isSaving)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("変わるフォルダ").font(.headline)
                result
                if let failure { Label(failure, systemImage: "xmark.octagon.fill").foregroundStyle(.red) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding([.horizontal, .top], 20)
            HStack {
                if isSaving { ProgressView().controlSize(.small) }
                Spacer()
                Button("キャンセル", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    // 途中で閉じると、できなかった理由を見せられない
                    .disabled(isSaving)
                Button("保存", action: submit)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canSave)
            }
            .padding(16)
        }
        .interactiveDismissDisabled(isSaving)
        .onChange(of: input) { failure = nil }
    }

    @ViewBuilder private var result: some View {
        // 保存した後は、読み直した内容と入力を比べても意味が無い
        if isSaving {
            Text("保存しています…").foregroundStyle(.secondary)
        } else {
            switch renames {
            case .success(let renames) where renames.isEmpty:
                Text("変わるものはありません").foregroundStyle(.secondary)
            case .success(let renames):
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(renames, id: \.self) { rename in
                            Text("\(rename.from.name ?? "") → \(rename.to.name ?? "")")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                .frame(maxHeight: 110)
                .fixedSize(horizontal: false, vertical: true)
            case .failure(let problem) where problem.isUnfilled:
                // まだ入れていないだけなので、間違いのようには見せない
                Text(problem.message).foregroundStyle(.secondary)
            case .failure(let problem):
                Label(problem.message, systemImage: "pencil.slash").foregroundStyle(.red)
            }
        }
    }

    private func submit() {
        guard canSave else { return }
        isSaving = true
        failure = nil
        Task {
            if await save() {
                dismiss()
            } else {
                // 帯はシートの後ろに隠れるので、ここに出す
                failure = store.problem
                store.problem = nil
                isSaving = false
            }
        }
    }
}
