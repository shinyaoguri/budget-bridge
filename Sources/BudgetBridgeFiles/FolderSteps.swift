import BudgetBridgeCore
import Foundation

/// いくつかのフォルダとファイルにまたがる変更の、1 つ分。どれも逆向きに行える
public enum FolderStep: Hashable, Sendable {
    case rename(URL, to: URL)
    /// 空のフォルダを作る
    case create(URL)
    /// 空のフォルダをゴミ箱へ移す。中に何かあれば失敗する
    case discard(URL)
    /// 予算のフォルダの `残額の計算.txt` の、段階の名前を合わせる
    case renameStages(in: URL, [StageRename])
    /// 予算のフォルダの `残額の計算.txt` の、残額から引くかどうかを変える
    case setRules(in: URL, [RuleChange])
    /// ルートの対象外の一覧の、場所を合わせる
    case renameExclusions(in: URL, [FolderRename])

    public var reversed: FolderStep {
        switch self {
        case .rename(let source, let destination): .rename(destination, to: source)
        case .create(let folder): .discard(folder)
        case .discard(let folder): .create(folder)
        case .setRules(let budget, let changes): .setRules(in: budget, changes.reversed().map(\.reversed))
        case .renameStages(let budget, let names): .renameStages(in: budget, names.map(\.reversed))
        case .renameExclusions(let root, let renames): .renameExclusions(in: root, renames.reversedRenames)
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
        case .setRules(let budget, let changes):
            let file = budget.appending(component: BalanceRules.fileName, directoryHint: .notDirectory)
            try updateText(at: file) { text throws(FolderWriteError) in
                var rules = BalanceRules(text: text)
                if let name = rules.apply(changes) { throw unwritable(stage: name) }
                return rules.text
            }
        case .renameStages(let budget, let names):
            let file = budget.appending(component: BalanceRules.fileName, directoryHint: .notDirectory)
            try updateText(at: file) { text throws(FolderWriteError) in
                var rules = BalanceRules(text: text)
                if let name = rules.rename(names) { throw unwritable(stage: name) }
                return rules.text
            }
        case .renameExclusions(let root, let renames):
            try updateText(at: FolderScanner.exclusionFile(in: root)) { text throws(FolderWriteError) in
                var list = ExclusionList(text: text)
                guard list.rename(renames) else { throw unwritableExclusion }
                return list.text
            }
        }
    }
}
