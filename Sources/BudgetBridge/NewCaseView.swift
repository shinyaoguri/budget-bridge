import BudgetBridgeCore
import BudgetBridgeFiles
import SwiftUI

/// 新しい案件の内容を打つシート。閉じるまで、フォルダは変えない。書類があれば、左に中身を出す
struct NewCaseView: View {
    @Environment(LedgerStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.amounts) private var amounts
    @State var new: NewCase
    var documents: DocumentImport?
    /// 作った先の予算を受け取る
    let created: (FolderPath) -> Void
    /// 選んでいない方の分け方で打った内容。選び直したら戻す
    @State private var regrouped: NewCase?
    @State private var submission = SheetSubmission()

    private var ledger: Ledger { store.ledger ?? Ledger() }

    /// 書類を読めるまでは作れない
    private var canCreate: Bool {
        new.problem(in: ledger) == nil && (documents == nil || documents?.documents != nil)
    }

    var body: some View {
        HStack(spacing: 0) {
            if let documents {
                VStack(spacing: 0) {
                    if documents.canRegroup || documents.position != nil {
                        groupingBar(for: documents).padding(12)
                        Divider()
                    }
                    DocumentPane(documents: documents)
                }
                .frame(width: 540)
                .disabled(submission.isRunning)
                .task { await documents.load() }
                Divider()
            }
            form
        }
        .frame(height: documents == nil ? 620 : 700)
        .onChange(of: new.draft) { submission.forgetRefusal() }
        .onChange(of: documents?.proposal) { fill() }
        // 作っている間に読めた値は、作れなかったときに入れる
        .onChange(of: submission.isRunning) { fill() }
        .task { await store.readTemplate() }
    }

    private func groupingBar(for documents: DocumentImport) -> some View {
        HStack {
            if documents.canRegroup {
                Picker(
                    "書類の分け方",
                    selection: Binding(get: { documents.grouping }, set: { regroup(documents, $0) })
                ) {
                    Text("1 つの案件にまとめる").tag(DocumentImport.Grouping.together)
                    Text("1 枚ずつ別の案件にする").tag(DocumentImport.Grouping.separate)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            Spacer()
            if let position = documents.position {
                Text("\(position.number) / \(position.total) 枚目").monospacedDigit()
            }
        }
    }

    /// フォルダ名ではなくメモに書くもの
    @ViewBuilder private var invoiceNumber: some View {
        TextField(Memo.invoiceNumberName, text: $new.invoiceNumber, prompt: Text("メモに書きます"))
            .onSubmit(create)
        CandidateButtons(
            label: "書類にある値", candidates: documents?.proposal.invoiceNumbers ?? [], title: \.self,
            isCurrent: { $0 == new.invoiceNumber }, choose: { new.choose(.invoiceNumber($0)) })
    }

    private var form: some View {
        VStack(spacing: 0) {
            Form {
                Section("新しい案件") {
                    CaseDraftFields(
                        draft: $new.draft, budget: new.budget,
                        proposal: documents?.proposal ?? DocumentProposal(),
                        choose: { new.choose($0) }, submit: create)
                    invoiceNumber
                    readingNote.font(.callout)
                }
                Section {
                    Picker("予算", selection: budget) {
                        if new.budget == nil { Text("選んでください").tag(FolderPath?.none) }
                        ForEach(ledger.budgets, id: \.path) { budget in
                            Text(amounts.hiding(in: budget.title)).tag(Optional(budget.path))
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
            .disabled(submission.isRunning)
            // 次の書類へ進んだら、送った位置と打っていた欄を引き継がない
            .id(new.id)
            SheetFooter(
                title: "できあがるフォルダ名", submission: submission,
                cancelLabel: documents?.position == nil ? "キャンセル" : "ここでやめる",
                cancelHelp: documents?.position == nil ? "" : "ここまでに作った案件は残る",
                confirmLabel: "作る", canConfirm: canCreate, confirm: create
            ) {
                InputOutcome(outcome: destination) {
                    Text(amounts.hiding(in: $0.name ?? "")).textSelection(.enabled)
                }
                if let title = new.suggestedTitle(in: ledger) {
                    Button("件名を「\(amounts.hiding(in: title))」にする") { new.draft.title = title }
                }
            } notes: {
                templateNote
                documentsNote
            } extraButtons: {
                // 最後の 1 枚でも残す。消すと隣のボタンがずれて、続けて押したときに押し間違える
                if documents?.position != nil {
                    Button("飛ばす", action: advance)
                        .disabled(submission.isRunning)
                        .help("この書類の案件は作らずに進む")
                }
            }
        }
        .frame(width: 480)
    }

    private var destination: Result<FolderPath, NewCaseProblem> {
        Result { () throws(NewCaseProblem) in try new.destination(in: ledger) }
    }

    @ViewBuilder private var templateNote: some View {
        switch store.template {
        case .none: EmptyView()
        case .loading: Text("メモのひな形を確かめています…").foregroundStyle(.secondary)
        case .ready: Text("「\(Memo.templateFileName)」の内容をメモに入れます").foregroundStyle(.secondary)
        case .failed:
            Label("メモのひな形を読めないので、使わずに作ります", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
        }
    }

    @ViewBuilder private var readingNote: some View {
        if let documents {
            if documents.isReading {
                Text("書類から値を読み取っています…").foregroundStyle(.secondary)
            } else if documents.proposal.isEmpty {
                Text("書類からは、金額や日付を読み取れませんでした").foregroundStyle(.secondary)
            } else {
                Text("書類から読み取った値です。違うことがあるので、左の書類と見比べてください").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var documentsNote: some View {
        if let documents {
            if documents.hasFailure {
                Label(
                    documents.included.count > 1
                        ? "入れられない書類があります。左の一覧から外すと作れます"
                        : documents.hasNext ? "この書類は入れられません。飛ばすと次へ進めます" : "この書類は入れられません",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.red)
            } else if let found = documents.documents {
                Text(SourceDocument.importNote(for: found)).foregroundStyle(.secondary)
            } else {
                Text("書類を読んでいます…").foregroundStyle(.secondary)
            }
        }
    }

    /// 選んだ予算の段階。流れごとに、段階の順
    private var stages: [StageFolder] {
        guard let budget = ledger.budgets.first(where: { $0.path == new.budget }) else { return [] }
        return budget.flows.flatMap { budget.stages(inFlow: $0) }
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

    private func fill() {
        if let documents, !submission.isRunning { new.fill(with: documents.proposal) }
    }

    /// 分け方を選び直す。打った内容は、分け方ごとに残す
    private func regroup(_ documents: DocumentImport, _ grouping: DocumentImport.Grouping) {
        guard grouping != documents.grouping else { return }
        var other = regrouped ?? new.following()
        other.take(placeOf: new)
        regrouped = new
        documents.group(grouping)
        show(other)
    }

    /// 次の書類の案件へ進む。残っていなければ閉じる
    private func advance() {
        guard let documents, documents.advance() else { return dismiss() }
        show(new.following())
    }

    private func show(_ next: NewCase) {
        new = next
        submission.reset()
        fill()
    }

    private func create() {
        guard canCreate, let budget = new.budget else { return }
        Task {
            let isDone = await submission.run(on: store) { () async throws(ChangeRefusal) in
                try await store.create(new, documents: documents?.documents ?? [])
            }
            guard isDone else { return }
            created(budget)
            advance()
        }
    }
}
