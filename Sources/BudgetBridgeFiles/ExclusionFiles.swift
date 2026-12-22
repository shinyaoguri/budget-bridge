import BudgetBridgeCore
import Foundation

extension FolderScanner {
    /// 管理の対象にしないフォルダ。一覧のファイルがあるのに読めなければ `nil`
    static func exclusions(in root: URL) -> [FolderPath]? {
        switch try? textFile(at: exclusionFile(in: root)) {
        case .missing: []
        case .text(let text): ExclusionList(text: text).paths
        case .unsupported, nil: nil
        }
    }

    fileprivate static func exclusionFile(in root: URL) -> URL {
        root.appending(component: ExclusionList.fileName, directoryHint: .notDirectory)
    }
}

extension FolderWriter {
    /// 管理の対象にしないフォルダの一覧に足すか、一覧から外す。指定したフォルダそのものには触れない。
    ///
    /// 読んでから書くまでを続けて行うので、ほかの行への変更は、その直前までのものが残る。
    public static func setExcluded(_ isExcluded: Bool, _ path: FolderPath, in root: URL)
        throws(FolderWriteError)
    {
        var failure: FolderWriteError? = .other("ほかのアプリが使用中です")
        var refusal: NSError?
        NSFileCoordinator().coordinate(
            writingItemAt: FolderScanner.exclusionFile(in: root), options: .forReplacing, error: &refusal
        ) { url in
            do {
                try setExcluded(isExcluded, path, inFileAt: url)
                failure = nil
            } catch MemoWriteError.changed {
                failure = .other("「\(ExclusionList.fileName)」が、ほかで書き換えられました")
            } catch MemoWriteError.failed(let reason) {
                failure = reason
            } catch {
                failure = reason(for: error)
            }
        }
        if let refusal { failure = reason(for: refusal) }
        if let failure { throw failure }
    }

    private static func setExcluded(_ isExcluded: Bool, _ path: FolderPath, inFileAt url: URL) throws {
        let current: String?
        switch try FolderScanner.textFile(at: url) {
        case .missing: current = nil
        case .text(let text): current = text
        case .unsupported:
            throw FolderWriteError.other("「\(ExclusionList.fileName)」が UTF-8 のテキストではありません")
        }
        var list = ExclusionList(text: current ?? "")
        if isExcluded {
            guard list.add(path) else {
                throw FolderWriteError.other("名前に「>」などがあり、一覧に書くと別の場所と読まれます")
            }
        } else {
            list.remove(path)
        }
        guard list.text != current ?? "" else { return }
        try replaceText(at: url, with: Data(list.text.utf8), expected: current)
    }
}
