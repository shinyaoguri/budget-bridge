import Foundation

/// 不具合の報告に添える診断情報 (docs/decisions/0138)。
///
/// 公開の Issue に載るので、名前・金額・パス・メモ・エラーの文を入れない。
public struct ProblemReport: Hashable, Sendable {
    /// できなかったこと 1 つ
    public struct Failure: Hashable, Sendable {
        public let text: String

        /// - Parameters:
        ///   - operation: 何をしようとしたか。名前やパスを混ぜられないよう、コードに書いた文だけを受け取る
        ///   - reason: なぜできなかったか。同じく、コードに書いた文だけを受け取る
        public init(_ operation: StaticString, reason: StaticString, codes: ErrorCodes? = nil) {
            text = "\(operation): \(reason)" + (codes.map { " (\($0.text))" } ?? "")
        }
    }

    /// 管理するフォルダの置き場所の種類。同期の不具合かどうかを見分ける
    public enum Storage: String, Sendable {
        case googleDrive = "Google Drive"
        case iCloud = "iCloud Drive"
        case otherCloud = "ほかのクラウド"
        case other = "その他"
        case unselected = "選んでいない"

        /// 場所の名前だけで見分ける。クラウドのフォルダ名にはメールアドレスが入るので、パスは持たない
        public init(root: URL?, home: URL) {
            guard let root else {
                self = .unselected
                return
            }
            let base = home.standardizedFileURL.pathComponents
            let path = root.standardizedFileURL.pathComponents
            guard path.starts(with: base) else {
                self = .other
                return
            }
            let inside = path.dropFirst(base.count)
            if inside.starts(with: ["Library", "Mobile Documents"]) {
                self = .iCloud
            } else if inside.starts(with: ["Library", "CloudStorage"]),
                let service = inside.dropFirst(2).first
            {
                self = service.hasPrefix("GoogleDrive-") ? .googleDrive : .otherCloud
            } else {
                self = .other
            }
        }
    }

    /// 覚えておく失敗の数。URL の長さにも上限があるので、少なくする
    public static let failureLimit = 5
    /// Issue のフォーム。配ったアプリが使い続けるので、名前と欄の `id` を変えない
    public static let templateName = "bug.yml"
    public static let fieldID = "diagnostics"

    /// 渡す診断情報の全文
    public let text: String

    public init(
        version: String, system: OperatingSystemVersion, storage: Storage, format: LedgerFormat,
        ledger: Ledger?, failures: [Failure]
    ) {
        var lines = [
            "BudgetBridge \(version) / macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion)",
            "保存場所: \(storage.rawValue)",
            "フォルダの形式: \(format.reportText) (アプリの番号 \(LedgerFormat.current))",
        ]
        if let ledger {
            let cases = ledger.budgets.map(\.cases.count).reduce(0, +)
            lines.append(
                "予算 \(ledger.budgets.count) / 案件 \(cases) / 確認が必要 \(ledger.reviews.count) / 未取得 \(ledger.unread.count)"
            )
        } else {
            lines.append("予算と案件: 読めていない")
        }
        lines.append("最近の失敗 (新しい順):" + (failures.isEmpty ? " なし" : ""))
        lines += failures.prefix(Self.failureLimit).map { "- \($0.text)" }
        text = lines.joined(separator: "\n")
    }

    /// 診断情報の欄を埋めた、Issue を書く画面
    public var url: URL? {
        var components = URLComponents(string: "https://github.com/shinyaoguri/budget-bridge/issues/new")
        components?.queryItems = [
            URLQueryItem(name: "template", value: Self.templateName),
            URLQueryItem(name: Self.fieldID, value: text),
        ]
        // `URLComponents` は `+` を残すが、受け取る側では空白になる
        let query = components?.percentEncodedQuery?.replacing("+", with: "%2B")
        components?.percentEncodedQuery = query
        return components?.url
    }
}

extension [ProblemReport.Failure] {
    /// 新しい失敗を先頭に足す。
    ///
    /// 読み直しは繰り返し失敗するので、同じものは 1 つにまとめ、ほかの失敗を押し出さないようにする。
    public mutating func remember(_ failure: ProblemReport.Failure) {
        removeAll { $0 == failure }
        insert(failure, at: 0)
        if count > ProblemReport.failureLimit { removeLast(count - ProblemReport.failureLimit) }
    }
}

extension LedgerFormat {
    fileprivate var reportText: String {
        switch self {
        case .supported: "読み書きできる"
        case .newer(let number): "新しい番号 \(number)"
        case .unreadable: "番号を読み取れない"
        case .unread: "読めていない"
        }
    }
}
