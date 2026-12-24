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

    static func exclusionFile(in root: URL) -> URL {
        root.appending(component: ExclusionList.fileName, directoryHint: .notDirectory)
    }
}

extension FolderWriter {
    static let unwritableExclusion = FolderWriteError.other("名前に「>」などがあり、一覧に書くと別の場所と読まれます")

    /// 管理の対象にしないフォルダの一覧に足すか、一覧から外す。指定したフォルダそのものには触れない。
    ///
    /// 読んでから書くまでを続けて行うので、ほかの行への変更は、その直前までのものが残る。
    public static func setExcluded(_ isExcluded: Bool, _ path: FolderPath, in root: URL)
        throws(FolderWriteError)
    {
        try updateText(at: FolderScanner.exclusionFile(in: root)) { text throws(FolderWriteError) in
            var list = ExclusionList(text: text)
            if isExcluded {
                guard list.add(path) else { throw unwritableExclusion }
            } else {
                list.remove(path)
            }
            return list.text
        }
    }
}
