import AppKit
import BudgetBridgeCore
import BudgetBridgeDocuments
import BudgetBridgeFiles
import Foundation

/// すでにある案件の書類
extension LedgerStore {
    /// 案件のフォルダの中を Finder で開く
    ///
    /// `NSWorkspace.open` は、名前が `.app` などで終わる案件を、フォルダではなくアプリとして開こうとする。
    func openFolder(
        of item: FolderPath,
        with open: (URL) -> Bool = { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: $0.path) }
    ) {
        guard let url = urls[item], open(url) else {
            problem = "「\(item.name ?? "")」を Finder で開けません。ほかで動かされたか、名前が変わったのかもしれません"
            return
        }
    }

    /// 書類を案件へ移して詳細を開き、読めた値を編集の欄に出す
    ///
    /// ほかの案件に入力の途中なら、その詳細は開いたままにして、書類だけを足す。
    func addDocuments(_ sources: [URL], to item: FolderPath) async {
        guard let root, !sources.isEmpty else { return }
        if edit?.hasUnsavedInput != true { selectedCase = item }
        let id = edit.flatMap { $0.card.id == item ? $0.id : nil }
        if let id { updateEdit(id) { $0.additions += 1 } }
        let (found, unreadable) = await read(sources)
        guard root == self.root else { return }

        // 読んでいる間に、案件を動かしたかもしれない
        let path = edit.flatMap { $0.id == id ? $0.card.id : nil } ?? item
        var added: [FolderChange] = []
        var failures = unreadable
        if let folder = urls[path] {
            let changes = found.map {
                FolderChange(
                    operation: .addDocument, source: folder, destination: folder, from: path, to: path,
                    documents: [$0.document])
            }
            let result = await run(changes)
            added = result.done
            failures += result.failures
        } else if !found.isEmpty {
            let reason = FolderWriteError.sourceMissing.message(for: .addDocument)
            failures += found.map { _ in ChangeFailure(item: nil, reason: reason) }
        }
        guard root == self.root else { return }
        report(failures, of: found.count + unreadable.count, kept: "足しませんでした")
        reportLeftBehind(in: added)
        guard let id, edit?.id == id else {
            // 詳細を開いていないので、足せたことを言葉で伝える
            if !added.isEmpty { notice = "「\(path.name ?? "")」に書類を \(added.count) 件足しました" }
            return
        }
        updateEdit(id) { $0.additions -= 1 }

        let data = Dictionary(
            found.map { ($0.document.source, $0.data) }, uniquingKeysWith: { first, _ in first })
        let documents = added.flatMap(\.documents)
        await readValues(of: documents.map(\.name), for: id) { data[documents[$0].source] }
    }

    /// ファイルを選ぶ画面で選んだ書類を足す。その後は、落としたときと同じ
    func addChosenDocuments(_ result: Result<[URL], any Error>, to item: FolderPath) async {
        switch result {
        case .success(let urls): await addDocuments(urls, to: item)
        case .failure(let error): problem = "書類を選べませんでした: \(error.localizedDescription)"
        }
    }

    /// 開いている案件の中の PDF から値を読み、編集の欄に出す。書類には触れない
    func readDocuments() async {
        guard let edit, !edit.isMissing, !edit.readings.isReading, let folder = urls[edit.card.id] else {
            return
        }
        let listed = await onOwnThread { try FolderScanner.files(in: folder).filter(\.isPDF).map(\.url) }
        switch listed {
        case .success(let files):
            await readValues(of: files.map(\.lastPathComponent), for: edit.id, startingOver: true) { index in
                let file = files[index]
                return try? await onOwnThread { try Data(contentsOf: file) }.get()
            }
        case .failure(let error): problem = "中の書類を読めません: \(error.localizedDescription)"
        }
    }

    /// 取得を待って 1 つが止まっても、ほかは読めるようにする。順番は変えない
    private func read(
        _ sources: [URL]
    ) async -> (found: [(document: SourceDocument, data: Data)], failures: [ChangeFailure]) {
        let sources = sources.uniqueFiles
        let tasks = sources.map { url in Task { await onOwnThread { try ReceivedFiles.read(url) } } }
        var found: [(document: SourceDocument, data: Data)] = []
        var failures: [ChangeFailure] = []
        for (url, task) in zip(sources, tasks) {
            switch await task.value {
            case .success(let document): found.append(document)
            case .failure(let error):
                let problem = error as? DocumentProblem ?? .other(error.localizedDescription)
                let reason = FolderWriteError.document(name: url.lastPathComponent, problem)
                failures.append(ChangeFailure(item: nil, reason: reason.message(for: .addDocument)))
            }
        }
        return (found, failures)
    }

    /// 書類ごとに、読めたものから順に編集の欄へ出す。詳細を閉じたら、残りは読まない
    ///
    /// - Parameter data: 書類の中身。読めなければ `nil`
    private func readValues(
        of names: [String], for id: CaseEdit.ID, startingOver: Bool = false,
        data: @escaping @MainActor (_ index: Int) async -> Data?
    ) async {
        guard edit?.id == id else { return }
        updateEdit(id) { $0.startReading(names, startingOver: startingOver) }
        let values = valueReader(for: id)
        var rest = names.indices.makeIterator()
        await values.readEach {
            self.edit?.id == id ? rest.next() : nil
        } read: { index in
            let name = names[index]
            if let data = await data(index), self.edit?.id == id,
                let facts = await values.facts(in: data, of: name)
            {
                let kind = DocumentKind.of(fileName: name, facts: facts)
                self.updateEdit(id) { $0.read(DocumentProposal.Source(kind: kind, facts: facts), from: name) }
            }
            self.updateEdit(id) { $0.finishReading(name) }
        } finish: {
            await values.suggestTitles {
                self.edit?.id == id ? self.edit?.documentToTitle : nil
            } start: { name in
                self.updateEdit(id) { $0.startSuggesting(name) }
            } keep: { name, title in
                self.updateEdit(id) { $0.suggest(title, for: name) }
            }
        }
        // 閉じた案件の書類の文字を残さない
        if edit?.id != id, valueReader?.edit == id { valueReader = nil }
    }

    /// 続けて足した書類の件名の案も 1 つずつ頼めるように、詳細を開いている間は同じものを使う
    private func valueReader(for id: CaseEdit.ID) -> DocumentValueReader<String> {
        if let valueReader, valueReader.edit == id { return valueReader.reader }
        let reader = DocumentValueReader<String>(extract: extract, suggest: suggest)
        valueReader = (id, reader)
        return reader
    }
}
