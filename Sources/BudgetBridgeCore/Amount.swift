import Foundation

/// 円の金額。`15000円+500円` のように足し算で書かれた内訳を保つ。
public struct Amount: Hashable, Sendable {
    /// 足し算の各項 (円)
    public let parts: [Int]
    /// `約` が付いている。まだ確定していない
    public let isApproximate: Bool

    public var yen: Int { parts.reduce(0, +) }

    /// 項が無い・負の項がある・大きすぎるときは `nil`
    public init?(parts: [Int], isApproximate: Bool = false) {
        guard (1...Self.maxParts).contains(parts.count),
            parts.allSatisfy({ (0...Self.maxPart).contains($0) })
        else { return nil }
        self.parts = parts
        self.isApproximate = isApproximate
    }

    /// 合計があふれない範囲に収めるための上限
    private static let maxPart = 999_999_999_999
    private static let maxParts = 20

    /// `12800円` `12,800円` `¥12800` `120万円` `約12800円` `15000円+500円` を読む
    public init?(text: some StringProtocol) {
        let terms = NameText.canonical(text).split(separator: "+", omittingEmptySubsequences: false)
        var parts: [Int] = []
        var isApproximate = false
        for term in terms {
            var rest = Substring(term.trimmingCharacters(in: .whitespaces))
            if rest.hasPrefix("約") {
                isApproximate = true
                rest = rest.dropFirst()
            }
            guard let yen = Self.yen(of: rest) else { return nil }
            parts.append(yen)
        }
        self.init(parts: parts, isApproximate: isApproximate)
    }

    nonisolated(unsafe) private static let yenPattern =
        /(¥)?([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(\.[0-9]+)?(万)?(円)?/

    private static func yen(of term: Substring) -> Int? {
        guard let match = term.wholeMatch(of: yenPattern),
            match.1 != nil || match.5 != nil,
            match.2.count <= 15,
            let value = Decimal(
                string: match.2.filter { $0 != "," } + (match.3 ?? ""),
                locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        // 小数は `1.5万円` のように、円に直すと割り切れるときだけ認める
        let yen = match.4 == nil ? value : value * 10_000
        guard yen <= Decimal(maxPart) else { return nil }
        let whole = NSDecimalNumber(decimal: yen).intValue
        return Decimal(whole) == yen ? whole : nil
    }

    /// `約12800円`。桁区切りは入れない
    public var text: String {
        (isApproximate ? "約" : "") + parts.map { "\($0)円" }.joined(separator: "+")
    }
}

/// 外貨の金額。控えであり、残額の計算には使わない。
public struct ForeignAmount: Hashable, Sendable {
    /// ISO 4217 の通貨コード
    public let currency: String
    public let value: Decimal

    public init(currency: String, value: Decimal) {
        self.currency = currency
        self.value = value
    }

    /// `$120` `120ドル` `120USD` `€99.5` を読む
    public init?(text: some StringProtocol) {
        let canonical = NameText.canonical(text)
        let number: Substring
        let unit: String
        if let match = canonical.wholeMatch(of: Self.marked) {
            (unit, number) = (String(match.1), match.2)
        } else if let match = canonical.wholeMatch(of: Self.followed) {
            (unit, number) = (match.2.uppercased(), match.1)
        } else {
            return nil
        }
        guard number.count <= 18, let currency = Self.currencies[unit],
            let value = Decimal(
                string: number.filter { $0 != "," }, locale: Locale(identifier: "en_US_POSIX"))
        else { return nil }
        self.init(currency: currency, value: value)
    }

    /// `$120`
    nonisolated(unsafe) private static let marked =
        /([$€£])([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?|[0-9]+(?:\.[0-9]+)?)/
    /// `120USD`
    nonisolated(unsafe) private static let followed =
        /([0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?|[0-9]+(?:\.[0-9]+)?) ?([A-Za-z]{3}|ドル|ユーロ|ポンド)/

    /// 読める通貨。`100PCS` のような数量を通貨と取り違えないように、列挙したものだけにする
    private static let currencies: [String: String] = {
        var table = [
            "$": "USD", "ドル": "USD", "€": "EUR", "ユーロ": "EUR", "£": "GBP", "ポンド": "GBP",
        ]
        for code in ["USD", "EUR", "GBP", "AUD", "CAD", "CHF", "CNY", "HKD", "KRW", "SGD", "TWD"] {
            table[code] = code
        }
        return table
    }()

    /// `$120`、ドル以外は `120EUR`
    public var text: String {
        currency == "USD" ? "$\(value)" : "\(value)\(currency)"
    }
}
