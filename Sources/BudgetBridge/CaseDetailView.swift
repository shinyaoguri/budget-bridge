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
    @Environment(SheetPresenter.self) private var sheets

    private var card: LocatedCase { edit.card }
    private var url: URL? { store.urls[card.id] }

    var body: some View {
        Form {
            CaseEditSections(edit: edit, close: close)
            // 見つからなくなっても、書きかけの文は写し取れるように残す
            if !edit.isMissing || edit.memo.edit?.isDirty == true { MemoSection(edit: edit) }
            if !edit.isMissing {
                Section {
                    PlacementPickers(card: card)
                    MergeCaseButton(card: card)
                }
                Section("中の書類") { documents }
            }
        }
        .formStyle(.grouped)
        .toolbar {
            // アイコンだけでは、何のフォルダのボタンか分からない
            Button("Finder で開く", systemImage: "folder") { store.openFolder(of: card.id) }
                .labelStyle(.titleAndIcon)
                .disabled(url == nil)
                .help("この案件のフォルダを Finder で開く")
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
            AddDocumentsButton { sheets.open(.addedDocuments) }
            if case .success(let files) = files, files.contains(where: \.isPDF) {
                Button("書類から読み取る") { Task { await store.readDocuments() } }
                    .disabled(edit.readings.isReading || edit.isSaving)
                    .help("中の PDF から金額や日付を読み、上の欄に候補を出します。保存するまで、フォルダ名は変わりません")
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .dropTarget(cornerRadius: Look.controlRadius, move: nil) { documents in
            NSApp.activate()
            Task { await store.addDocuments(documents, to: card.id) }
        }
        .fileImporter(
            isPresented: sheets.isChoosing(.addedDocuments), allowedContentTypes: [.data],
            allowsMultipleSelection: true
        ) { result in
            Task { await store.addChosenDocuments(result, to: card.id) }
        }
        // 選んでいる間に案件が無くなると、閉じたことが届かない。開いたままとみなすと、何も開けなくなる
        .onDisappear { sheets.close(.addedDocuments) }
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

/// 書類を足す欄。押すと選ぶ画面を開く
///
/// 落としたものは、これを囲む「中の書類」全体が受ける。ここにも落とす先を重ねると、外側に届かなくなる。
private struct AddDocumentsButton: View {
    let choose: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 4) {
                Label("書類を追加…", systemImage: "plus").foregroundStyle(.tint)
                Text("クリックして選ぶか、ここにドロップすると、この案件へ移します").font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .background(isHovering ? Look.well : .clear, in: .rect(cornerRadius: Look.controlRadius))
            .overlay {
                RoundedRectangle(cornerRadius: Look.controlRadius)
                    .strokeBorder(.secondary, style: StrokeStyle(lineWidth: 1, dash: [4]))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help("選んだ書類を、この案件へ移します。元の場所からは無くなり、⌘Z で戻せます")
    }
}
