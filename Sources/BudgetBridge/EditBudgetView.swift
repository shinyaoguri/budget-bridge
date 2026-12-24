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

/// すでにある予算の名前・金額と段階を変えるシート。保存するまで、フォルダは変えない
struct EditBudgetView: View {
    @Environment(LedgerStore.self) private var store
    @State var edit: BudgetEdit

    private var plan: Result<BudgetEdit.Plan, BudgetProblem> {
        Result { () throws(BudgetProblem) in try store.plan(for: edit, in: store.ledger ?? Ledger()) }
    }

    var body: some View {
        FolderEditSheet(
            changes: plan.map(\.lines), input: [edit.name, edit.amount, edit.flows.map(\.stages)],
            save: { await store.save(edit) }
        ) { save, scroller in
            Section("予算") {
                TextField("予算の名前", text: $edit.name, prompt: Text("例: 科研費A")).onSubmit(save)
                TextField("金額", text: $edit.amount, prompt: Text("無ければ、残額は計算しません")).onSubmit(save)
            }
            ForEach($edit.flows) { $flow in
                Section {
                    StageList(
                        stages: $flow.stages, scroller: scroller, deducts: { edit.deducts($0) },
                        setDeducts: { edit.setDeducts($0, for: $1) }, isFilled: isFilled
                    )
                    .onSubmit(save)
                } header: {
                    StageListHeader(title: flow.name.map { "段階 (\($0))" } ?? "段階")
                } footer: {
                    if flow.stages.contains(where: isFilled) {
                        Text("案件などが入っている段階は消せません。先に案件を移してください")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .frame(width: 480, height: 640)
    }

    private func isFilled(_ stage: NewStage) -> Bool {
        !edit.canRemove(stage, in: store.ledger ?? Ledger(), excluded: store.exclusions ?? [])
    }
}

extension BudgetEdit.Plan {
    /// 何が変わるか。1 行に 1 つ
    fileprivate var lines: [String] {
        let stages = renames.filter { $0.to.parent == $0.from.parent && $0.to != budget }
            .sorted { $0.to.description.localizedStandardCompare($1.to.description) == .orderedAscending }
        return renames.filter { $0.to == budget }.map(\.line) + stages.map(\.line)
            + created.map { "\($0.name ?? "") を作る" }
            + removed.map { "\($0.name ?? "") をゴミ箱へ移す" }
            + rules.compactMap { rule in
                // 消す段階の行は、段階と一緒に無くなる
                guard rule.new != nil || !removed.contains(where: { rule.isFor($0) }) else { return nil }
                return "「\(rule.stage)」を残額から\(rule.new == false ? "引かない" : "引く")"
            }
    }
}

extension RuleChange {
    fileprivate func isFor(_ stage: FolderPath) -> Bool {
        stage.name.flatMap(Stage.init(folderName:))?.name == self.stage
    }
}

extension FolderRename {
    fileprivate var line: String { "\(from.name ?? "") → \(to.name ?? "")" }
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
        FolderEditSheet(
            changes: plan.map { $0.map(\.line) }, input: [period.name], save: { await store.save(period) }
        ) { save, _ in
            Section("まとまり") {
                TextField("まとまりの名前", text: $period.name, prompt: Text("例: 2026年度")).onSubmit(save)
            }
        }
        .frame(width: 420, height: 260)
    }
}

/// 名前を変えるシートに共通の、変わるものの一覧とボタン
private struct FolderEditSheet<Fields: View>: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    /// 変わるもの。1 行に 1 つ
    let changes: Result<[String], BudgetProblem>
    /// 入力した内容。変わったら、前にできなかった理由を消す
    let input: [AnyHashable]
    /// 保存できたか
    let save: () async -> Bool
    @ViewBuilder let fields: (_ save: @escaping () -> Void, _ scroller: ScrollViewProxy) -> Fields
    @State private var isSaving = false
    /// 保存しようとして、できなかった理由
    @State private var failure: String?

    private var canSave: Bool { !isSaving && (try? changes.get())?.isEmpty == false }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroller in
                Form { fields(submit, scroller) }
                    .formStyle(.grouped)
                    .disabled(isSaving)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Text("変わるもの").font(.headline)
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
            switch changes {
            case .success(let lines) where lines.isEmpty:
                Text("変わるものはありません").foregroundStyle(.secondary)
            case .success(let lines):
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(lines, id: \.self) { Text($0) }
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
