import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation

extension LedgerStore {
    /// 今の状態から、不具合の報告に添える診断情報を作る
    func problemReport(
        version: String? = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String,
        system: OperatingSystemVersion = ProcessInfo.processInfo.operatingSystemVersion,
        home: URL = .homeDirectory
    ) -> ProblemReport {
        ProblemReport(
            version: version ?? "不明", system: system, storage: .init(root: root, home: home), format: format,
            ledger: ledger, failures: recentFailures)
    }
}

extension ProblemReport.Failure {
    /// エラーの種類と番号だけを残し、名前やパスの入りうる文は捨てる
    init(_ operation: StaticString, _ error: any Error) {
        switch error {
        case let error as FolderWriteError:
            self.init(operation, reason: error.reportReason, codes: error.codes)
        case MemoWriteError.failed(let error):
            self.init(operation, reason: error.reportReason, codes: error.codes)
        default: self.init(operation, reason: "その他", codes: ErrorCodes(error))
        }
    }
}

extension FolderChange.Operation {
    /// 報告に載せる名前。取り消しも見分けられるように、`undoName` より細かく分ける
    var reportName: StaticString {
        switch self {
        case .move: "取引の移動"
        case .rename: "取引の改名"
        case .create: "取引の作成"
        case .uncreate: "取引の作成の取り消し"
        case .createBudget: "予算の作成"
        case .discardBudget: "予算の作成の取り消し"
        case .exclude: "対象外にする"
        case .include: "対象に戻す"
        case .addDocument: "書類の追加"
        case .discardDocument: "書類の追加の取り消し"
        case .merge: "取引のまとめ"
        case .separate: "取引のまとめの取り消し"
        case .editBudget: "予算の変更"
        case .editKinds: "支出の種別の変更"
        case .editStartingStages: "新しい予算の段階の変更"
        case .renamePeriod: "まとまりの改名"
        case .deleteBudget: "予算の削除"
        case .deleteCase: "取引の削除"
        }
    }
}

extension FolderWriteError {
    fileprivate var reportReason: StaticString {
        switch self {
        case .nameTaken: "同じ名前がある"
        case .sourceMissing: "変えるものが無い"
        case .destinationMissing: "行き先が無い"
        case .notPermitted: "権限が無い"
        case .notDownloaded: "取得できない"
        case .nameTooLong: "名前が長すぎる"
        case .notEmpty: "中に何かある"
        case .document(_, let problem): problem.reportReason
        case .originalPlaceTaken: "書類を戻す場所に同じ名前がある"
        case .originalPlaceMissing: "書類を戻す場所が無い"
        case .alreadyInside: "同じ書類が入っている"
        case .memoChanged: "メモが変わっていた"
        case .leftHalfway: "途中で止まり、元に戻せなかった"
        case .other: "その他"
        }
    }

    fileprivate var codes: ErrorCodes? {
        switch self {
        case .other(_, let codes), .document(_, .other(_, let codes)): codes
        default: nil
        }
    }
}

extension DocumentProblem {
    fileprivate var reportReason: StaticString {
        switch self {
        case .isFolder: "書類がフォルダだった"
        case .isGoogleFile: "書類が Google ドキュメントなどだった"
        case .missing: "元の書類が無い"
        case .notPermitted: "書類を読む権限が無い"
        case .notDownloaded: "書類を取得できない"
        case .changed: "元の書類が変わっていた"
        case .other: "書類のその他"
        }
    }
}
