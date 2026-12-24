import AppKit
import BudgetBridgeCore
import BudgetBridgeFiles
import SwiftUI

/// 選んだ案件の内容の編集と、中の書類
struct CaseDetailView: View {
    @Environment(LedgerStore.self) private var store
    let edit: CaseEdit
    let close: () -> Void
    @State private var files: Result<[CaseFile], any Error>?

    private var card: Board.Card { edit.card }
    private var url: URL? { store.urls[card.id] }

    var body: some View {
        Form {
            CaseEditSections(edit: edit, close: close)
            // 見つからなくなっても、書きかけの文は写し取れるように残す
            if !edit.isMissing || edit.memo.edit?.isDirty == true { MemoSection(edit: edit) }
            if !edit.isMissing {
                Section {
                    LabeledContent("予算", value: card.budgetName)
                    if let flow = card.item.flow { LabeledContent("流れ", value: flow) }
                    LabeledContent("段階") {
                        StageLabel(name: card.item.stage.name, branch: card.item.stage.branch)
                    }
                    MoveMenu(card: card)
                }
                Section("中の書類") { documents }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            Button("Finder で表示", systemImage: "folder") {
                if let url { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            .disabled(url == nil)
            Button("詳細を閉じる", systemImage: "sidebar.trailing", action: close)
        }
        // 読み直すたびに、開いている案件の中も読み直す
        .task(id: Reading(url: url, at: store.lastRead)) { await readFiles() }
        .task(id: Reading(url: url, at: store.lastRead)) { await store.readMemo() }
    }

    private struct Reading: Hashable {
        let url: URL?
        let at: Date?
    }

    /// 行ごとに分けると、行の間に落としたものを受けられない
    private var documents: some View {
        VStack(alignment: .leading, spacing: 10) {
            fileList
            if edit.additions > 0 {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("書類を足しています…").foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("ここに落とすと、写しを足します").font(.caption).foregroundStyle(.secondary)
                Spacer()
                if case .success(let files) = files, files.contains(where: \.isPDF) {
                    Button("書類から読み取る") { Task { await store.readDocuments() } }
                        .disabled(edit.readings.isReading || edit.isSaving)
                        .help("中の PDF から金額や日付を読み、上の欄に候補を出します。保存するまで、フォルダ名は変わりません")
                }
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .dropTarget(cornerRadius: 6, move: nil) { documents in
            NSApp.activate()
            Task { await store.addDocuments(documents, to: card.id) }
        }
    }

    @ViewBuilder private var fileList: some View {
        switch files {
        case nil: ProgressView().controlSize(.small)
        case .failure(let error): Text(error.localizedDescription).foregroundStyle(.secondary)
        case .success(let files) where files.isEmpty: Text("書類はありません").foregroundStyle(.secondary)
        case .success(let files):
            ForEach(files) { file in
                Button {
                    NSWorkspace.shared.open(file.url)
                } label: {
                    Label(file.name, systemImage: file.isFolder ? "folder" : "doc").lineLimit(2)
                }
                .buttonStyle(.link)
            }
        }
    }

    private func readFiles() async {
        guard let url else { return }
        let found: Result<[CaseFile], any Error> = await withCheckedContinuation { continuation in
            Thread.detachNewThread {
                continuation.resume(returning: Result { try FolderScanner.files(in: url) })
            }
        }
        if !Task.isCancelled { files = found }
    }
}
