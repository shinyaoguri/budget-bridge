import AppKit
import BudgetBridgeCore
import BudgetBridgeFiles
import SwiftUI

/// 選んだ案件の内容と、中の書類
struct CaseDetailView: View {
    @Environment(LedgerStore.self) private var store
    let card: Board.Card
    let close: () -> Void
    @State private var files: Result<[CaseFile], any Error>?

    private var name: CaseName { card.item.name }
    private var url: URL? { store.urls[card.id] }

    var body: some View {
        Form {
            Section {
                Text(name.title.isEmpty ? "件名なし" : name.title).font(.title3).textSelection(.enabled)
                ForEach(card.item.issues, id: \.self) { issue in
                    Label(issue.message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(
                        .orange)
                }
                if card.item.isMissingDate {
                    Label(Review.Reason.missingDate.message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            Section {
                LabeledContent("予算", value: card.budgetName)
                if let flow = card.item.flow { LabeledContent("流れ", value: flow) }
                LabeledContent("段階", value: card.item.stage.name)
                LabeledContent("日付", value: name.date?.text ?? "なし")
                LabeledContent("金額", value: name.amount?.display ?? "なし")
                if let amount = name.amount, amount.parts.count > 1 {
                    LabeledContent("合計", value: amount.yen.yenText)
                }
                if let foreign = name.foreignAmount { LabeledContent("外貨", value: foreign.text) }
                if !name.labels.isEmpty {
                    LabeledContent("ラベル", value: name.labels.map { "#\($0)" }.joined(separator: " "))
                }
            }
            Section { MoveMenu(card: card) }
            Section("中の書類") { fileList }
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
        .onChange(of: card.id) { files = nil }
    }

    private struct Reading: Hashable {
        let url: URL?
        let at: Date?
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
