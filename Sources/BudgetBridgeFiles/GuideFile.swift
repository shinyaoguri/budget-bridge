import BudgetBridgeCore
import Foundation

/// 人と AI に向けた案内を、ルートに置く・取り除く
extension FolderWriter {
    /// 同じ名前のものがあれば、何も変えない
    ///
    /// - Returns: 置いたか
    public static func addGuide(_ guide: RootGuide, to root: URL) throws(FolderWriteError) -> Bool {
        var isAdded = false
        try coordinate(file(of: guide, in: root), options: []) { file in
            do {
                try replaceText(at: file, with: Data(guide.text.utf8), expected: nil)
                isAdded = true
                return nil
            } catch MemoWriteError.changed {
                return nil
            } catch MemoWriteError.failed(let reason) {
                return reason
            } catch { return reason(for: error) }
        }
        return isAdded
    }

    /// 置いたときのままなら、ゴミ箱へ移す。書き換えられていれば残す
    public static func discardGuide(
        _ guide: RootGuide, from root: URL, trash: (URL) throws -> Void = moveToTrash
    ) throws(FolderWriteError) {
        try coordinate(file(of: guide, in: root), options: .forDeleting) { file in
            do {
                guard try FolderScanner.textFile(at: file) == .text(guide.text) else { return nil }
                try trash(file)
                return nil
            } catch { return reason(for: error) }
        }
    }

    private static func file(of guide: RootGuide, in root: URL) -> URL {
        root.appending(component: guide.fileName, directoryHint: .notDirectory)
    }
}
