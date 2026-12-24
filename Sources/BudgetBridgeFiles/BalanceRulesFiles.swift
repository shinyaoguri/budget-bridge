import BudgetBridgeCore
import Foundation

extension FolderWriter {
    /// 予算のフォルダの `残額の計算.txt` で、段階を残額から引くかどうかを決める。
    ///
    /// 読んでから書くまでを続けて行うので、ほかの行への変更は、その直前までのものが残る。
    ///
    /// - Parameter deducts: `nil` なら行を消す。行の無い段階は引く
    public static func setRule(_ deducts: Bool?, for stage: String, in budget: URL) throws(FolderWriteError) {
        let file = budget.appending(component: BalanceRules.fileName, directoryHint: .notDirectory)
        try updateText(at: file) { text throws(FolderWriteError) in
            var rules = BalanceRules(text: text)
            guard rules.set(deducts, for: stage) else {
                throw unwritable(stage: stage)
            }
            return rules.text
        }
    }

    static func unwritable(stage: String) -> FolderWriteError {
        .other("段階「\(stage)」の名前は、「\(BalanceRules.fileName)」に書くと別の意味に読まれます")
    }

    /// 人への説明を兼ねるテキストの、一部だけを書き換える。無ければ作る。
    ///
    /// - Parameter change: 今の中身から、新しい中身を作る。同じなら何も書かない
    static func updateText(
        at file: URL, _ change: (_ text: String) throws(FolderWriteError) -> String
    ) throws(FolderWriteError) {
        let name = file.lastPathComponent
        var failure: FolderWriteError? = .other("ほかのアプリが使用中です")
        var refusal: NSError?
        NSFileCoordinator().coordinate(writingItemAt: file, options: .forReplacing, error: &refusal) { url in
            do {
                let current: String?
                switch try FolderScanner.textFile(at: url) {
                case .missing: current = nil
                case .text(let text): current = text
                case .unsupported: throw FolderWriteError.other("「\(name)」が UTF-8 のテキストではありません")
                }
                let new = try change(current ?? "")
                if new != current ?? "" { try replaceText(at: url, with: Data(new.utf8), expected: current) }
                failure = nil
            } catch MemoWriteError.changed {
                failure = .other("「\(name)」が、ほかで書き換えられました")
            } catch MemoWriteError.failed(let reason) {
                failure = reason
            } catch {
                failure = reason(for: error)
            }
        }
        if let refusal { failure = reason(for: refusal) }
        if let failure { throw failure }
    }
}
