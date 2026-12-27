import BudgetBridgeCore
import Foundation

/// いくつかのフォルダやメモにまたがる変更の、1 つ分。どれも逆向きに行える
public enum FolderStep: Hashable, Sendable {
    case rename(URL, to: URL)
    /// 空のフォルダを作る
    case create(URL)
    /// 空のフォルダをゴミ箱へ移す。中に何かあれば失敗する
    case discard(URL)
    /// フォルダの `メモ.txt` を書き換える。`nil` はファイルが無いこと。今の中身が `from` と違えば失敗する
    case writeMemo(in: URL, from: String?, to: String?)
    /// 案件のフォルダを、中にこれだけがあれば、ゴミ箱へ移す
    case discardCase(URL, memo: Data?, documents: [SourceDocument])
    /// ゴミ箱へ移した案件のフォルダを、作り直す。書類は `source` から写す
    case createCase(URL, memo: Data?, documents: [SourceDocument])

    public var reversed: FolderStep {
        switch self {
        case .rename(let source, let destination): .rename(destination, to: source)
        case .create(let folder): .discard(folder)
        case .discard(let folder): .create(folder)
        case .writeMemo(let folder, let old, let new): .writeMemo(in: folder, from: new, to: old)
        case .discardCase(let folder, let memo, let documents):
            .createCase(folder, memo: memo, documents: documents)
        case .createCase(let folder, let memo, let documents):
            .discardCase(folder, memo: memo, documents: documents)
        }
    }
}

/// 1 回の改名では済まない変更をまとめて行う (docs/decisions/0073)
extension FolderWriter {
    /// 順に行う。途中でできなくなったら、済んだものを逆の順に戻してから失敗する
    ///
    /// - Parameters:
    ///   - move: フォルダを改名する処理
    ///   - trash: ゴミ箱へ移す処理
    public static func perform(
        _ steps: [FolderStep], move: (_ source: URL, _ destination: URL) throws -> Void = move,
        trash: (URL) throws -> Void = moveToTrash
    ) throws(FolderWriteError) {
        var done: [FolderStep] = []
        for step in steps {
            do {
                try perform(step, move: move, trash: trash)
                done.append(step)
            } catch {
                let cause = reason(for: error)
                // 1 つ戻せなくても、残りは戻す
                var isRestored = true
                for step in done.reversed() {
                    do { try perform(step.reversed, move: move, trash: trash) } catch { isRestored = false }
                }
                throw isRestored ? cause : .leftHalfway
            }
        }
    }

    private static func perform(
        _ step: FolderStep, move: (URL, URL) throws -> Void, trash: (URL) throws -> Void
    ) throws {
        switch step {
        case .rename(let source, let destination): try move(source, destination)
        case .create(let folder): try create(folder)
        case .discard(let folder): try discard(folder, containing: [], trash: trash)
        case .writeMemo(let folder, let old, let new?):
            do { try saveMemo(new, in: folder, replacing: old) } catch {
                switch error {
                case .changed: throw FolderWriteError.memoChanged
                case .failed(let reason): throw reason
                }
            }
        case .writeMemo(let folder, let old, nil): try discardMemo(in: folder, holding: old, trash: trash)
        case .discardCase(let folder, let memo, let documents):
            try discard(folder, memo: memo, documents: documents, trash: trash)
        case .createCase(let folder, let memo, let documents):
            try create(folder, memo: memo, documents: documents, trash: trash)
        }
    }

    /// 書いたときのままなら、ゴミ箱へ移す
    private static func discardMemo(
        in folder: URL, holding text: String?, trash: (URL) throws -> Void
    ) throws(FolderWriteError) {
        let file = folder.appending(component: Memo.fileName, directoryHint: .notDirectory)
        try coordinate(file, options: .forDeleting) { file in
            do {
                guard case .text(let found) = try FolderScanner.textFile(at: file),
                    let text, found.utf8.elementsEqual(text.utf8)
                else { return .memoChanged }
                try trash(file)
                return nil
            } catch { return reason(for: error) }
        }
    }
}
