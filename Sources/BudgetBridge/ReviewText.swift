import BudgetBridgeCore
import BudgetBridgeFiles

extension Review.Reason {
    /// 何を確かめればよいか
    var message: String {
        switch self {
        case .name(let issue): issue.message
        case .duplicateName: "同じ名前の案件がほかにもあります"
        case .noBudgetAmount: "金額の無い予算のまま、手続きが進んでいます"
        case .missingDate: "日付がありません。決済日を付けてください"
        case .caseOutsideStage: "段階のフォルダに入っていません"
        case .stageWithoutNumber: "段階らしいフォルダですが、2 桁の番号で始まっていません"
        case .noCompletedStage: "完了 (80 番台) の段階がありません"
        case .singleStage: "段階が 1 つしかなく、段階の並びか決められません"
        case .looseDocument: "書類が、案件のフォルダに入っていません"
        }
    }
}

extension NameIssue {
    var message: String {
        switch self {
        case .missingTitle: "件名がありません"
        case .impossibleDate(let text): "「\(text)」は暦に無い日付です"
        case .multipleAmounts(let amounts):
            "円の金額が 2 つ以上あります (\(amounts.map(\.display).joined(separator: "、")))"
        case .multipleForeignAmounts(let amounts):
            "外貨の金額が 2 つ以上あります (\(amounts.map(\.text).joined(separator: "、")))"
        case .unclearAmount(let text): "「\(text)」が金額か決められません。金額なら「円」を付けてください"
        case .possibleCopy: "複製されたまま残っているかもしれません"
        }
    }
}

extension Ledger {
    /// 残額に数えられなかった理由
    func uncountedReason(at path: FolderPath) -> String {
        if unread.contains(path) { return "まだ中を読めていません (未取得)" }
        let reasons = reviews.filter { $0.path == path }.map(\.reason.message)
        return reasons.isEmpty ? "円の金額がありません" : reasons.joined(separator: "。")
    }
}

extension Amount {
    /// 画面に出す形。カンマを付ける
    var display: String {
        (isApproximate ? "約" : "") + parts.map(\.yenText).joined(separator: " + ")
    }
}

extension Int {
    var yenText: String { formatted(.number.grouping(.automatic)) + "円" }
}

extension MoveProblem {
    var message: String {
        switch self {
        case .noStage(let budget, let stage):
            "「\(budget)」に「\(stage)」の段階が無いので、移しませんでした。Finder で段階のフォルダを作ると移せます"
        case .ambiguousStage(let budget, let stage):
            "「\(budget)」に「\(stage)」の段階が 2 つ以上あるので、移しませんでした"
        case .notFound: "案件か移動先が見つからないので、移しませんでした。読み直してください"
        }
    }
}

extension FolderWriteError {
    var message: String {
        switch self {
        case .nameTaken: "移動先に同じ名前の案件があるので、移しませんでした"
        case .sourceMissing: "案件のフォルダが見つからないので、移しませんでした。ほかで動かされたかもしれません"
        case .destinationMissing: "移動先の段階のフォルダが見つからないので、移しませんでした"
        case .notPermitted: "変更する権限が無いので、移しませんでした"
        case .notDownloaded: "移動先を取得できないので、移しませんでした。接続を確かめてください"
        case .other(let reason): "移せませんでした: \(reason)"
        }
    }
}
