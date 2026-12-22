import Foundation

/// 書類の種類
public enum DocumentKind: String, CaseIterable, Sendable {
    case quotation = "見積書"
    case deliveryNote = "納品書"
    case invoice = "請求書"
    case receipt = "領収書"

    fileprivate var words: [String] {
        switch self {
        case .quotation: ["見積書", "quotation", "estimate"]
        case .deliveryNote: ["納品書", "packingslip", "deliverynote"]
        case .invoice: ["請求書", "invoice"]
        case .receipt: ["領収書", "領収証", "receipt"]
        }
    }

    /// 名前や見出しに含まれる種類。2 つ以上あれば、先に書かれている方
    public init?(in text: String) {
        let text = compact(text)
        let found = Self.allCases.compactMap { kind in
            kind.words.compactMap { text.range(of: $0)?.lowerBound }.min().map { (kind: kind, at: $0) }
        }
        guard let first = found.min(by: { $0.at < $1.at }) else { return nil }
        self = first.kind
    }
}

/// 書類の文字から、規則で見つけた候補。確からしい順に並べる
public struct DocumentFacts: Hashable, Sendable {
    /// 円の金額
    public let amounts: [Int]
    public let dates: [CalendarDate]
    public let kind: DocumentKind?

    /// - Parameter lines: 上から順の行。左右に並んだ文字は 1 行にまとめておく
    public init(lines: [String]) {
        let lines = lines.map(NameText.canonical).filter { !$0.isEmpty }
        amounts = Self.ranked(
            in: lines, values: Self.yen, score: Self.amountScore, isBefore: { $0 > $1 })
        dates = Self.ranked(in: lines, values: Self.dates, score: Self.dateScore, isBefore: nil)
        kind = Self.kind(in: lines)
    }

    private struct Found<Value> {
        let value: Value
        let range: Range<String.Index>
    }

    /// 値のすぐ前にある言葉で、確からしさを決める。
    ///
    /// 言葉だけの行があれば、2 行先までにある、言葉の付いていない値のものとみなす。
    ///
    /// - Parameter isBefore: 確からしさが同じときの順。`nil` なら書かれた順
    private static func ranked<Value: Hashable>(
        in lines: [String], values: (String) -> [Found<Value>], score: (String) -> Int?,
        isBefore: ((Value, Value) -> Bool)?
    ) -> [Value] {
        var best: [Value: (score: Int, order: Int)] = [:]
        var pending: (score: Int, line: Int)?
        for (index, line) in lines.enumerated() {
            var start = line.startIndex
            for found in values(line) {
                var points = score(compact(line[start..<found.range.lowerBound]))
                if points == nil, let label = pending, index - label.line <= 2 { points = label.score }
                pending = nil
                start = found.range.upperBound
                let new = (score: points ?? unlabeled, order: best[found.value]?.order ?? best.count)
                if new.score > best[found.value]?.score ?? -1 { best[found.value] = new }
            }
            if let label = score(compact(line[start...])) { pending = (label, index) }
        }
        return best.sorted { lhs, rhs in
            if lhs.value.score != rhs.value.score { return lhs.value.score > rhs.value.score }
            return isBefore?(lhs.key, rhs.key) ?? (lhs.value.order < rhs.value.order)
        }.map(\.key)
    }

    private static let unlabeled = 20

    // MARK: 金額

    private static func yen(in line: String) -> [Found<Int>] {
        // 文字認識では `¥` が `\` になることがある
        let pattern =
            /(?:[¥\\]|JPY) ?(?<a>[0-9]{1,3}(?:, ?[0-9]{3})+|[0-9]+)|(?<b>[0-9]{1,3}(?:, ?[0-9]{3})+|[0-9]+) ?(?:円|JPY)|(?<c>[0-9]{1,3}(?:,[0-9]{3})+)/
        return line.matches(of: pattern).compactMap { match in
            let before = line[..<match.range.lowerBound].last { !$0.isWhitespace }
            // 値引きや返金は、払った金額ではない
            guard !["-", "▲", "△", "−"].contains(before),
                let digits = match.output.a ?? match.output.b ?? match.output.c,
                let value = Int(digits.filter(\.isDigit)), value > 0
            else { return nil }
            return Found(value: value, range: match.range)
        }
    }

    private static func amountScore(_ label: String) -> Int? {
        var label = label
        for note in ["消費税込", "税込", "taxincluded"] { label = label.replacingOccurrences(of: note, with: "") }
        if contains(
            label,
            [
                "小計", "subtotal", "税", "tax", "送料", "shipping", "手数料", "ポイント", "割引", "値引", "discount", "対象",
                "単価", "unitprice", "お預", "お釣",
            ])
        {
            return 5
        }
        if contains(
            label,
            [
                "請求金額", "請求額", "請求合計", "支払金額", "支払い金額", "支払額", "支払合計", "支払い合計", "領収金額", "領収額", "見積金額",
                "合計金額", "総合計", "総額", "注文合計", "grandtotal", "amountdue", "totaldue", "amountpaid",
                "ordertotal",
            ])
        {
            return 100
        }
        if contains(label, ["合計", "total"]) { return 60 }
        return contains(label, ["金額", "amount"]) ? 30 : nil
    }

    // MARK: 日付

    private static func dates(in line: String) -> [Found<CalendarDate>] {
        var found: [Found<CalendarDate>] = []
        func add(_ year: Int?, _ month: Int?, _ day: Int?, at range: Range<String.Index>) {
            guard let year, let month, let day,
                let date = CalendarDate(year: year, month: month, day: day)
            else { return }
            found.append(Found(value: date, range: range))
        }
        for match in line.matches(
            of: /(20[0-9]{2}) ?[年\/.\-] ?([0-9]{1,2}) ?[月\/.\-] ?([0-9]{1,2})(?![0-9])/)
        {
            add(Int(match.1), Int(match.2), Int(match.3), at: match.range)
        }
        for match in line.matches(
            of: /(?:令和|R) ?([0-9]{1,2}|元) ?[年\/.\-] ?([0-9]{1,2}) ?[月\/.\-] ?([0-9]{1,2})(?![0-9])/)
        {
            let year = match.1 == "元" ? 1 : Int(match.1)
            add(year.map { $0 + 2018 }, Int(match.2), Int(match.3), at: match.range)
        }
        for match in line.matches(of: /([A-Za-z]{3,9})\.? ([0-9]{1,2}),? (20[0-9]{2})/) {
            add(Int(match.3), month(match.1), Int(match.2), at: match.range)
        }
        for match in line.matches(of: /([0-9]{1,2}) ([A-Za-z]{3,9})\.?,? (20[0-9]{2})/) {
            add(Int(match.3), month(match.2), Int(match.1), at: match.range)
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func month(_ name: Substring) -> Int? {
        let names = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        return names.firstIndex { name.lowercased().hasPrefix($0) }.map { $0 + 1 }
    }

    /// 案件の日付は決済日。請求書払いでは請求書の日付を使う (docs/folder-format.md)
    private static func dateScore(_ label: String) -> Int? {
        if contains(
            label,
            [
                "期限", "期日", "有効", "納期", "届け", "配達", "配送", "出荷", "発送", "登録", "印刷", "due", "expir", "deliver",
                "shipped",
            ])
        {
            return 5
        }
        if contains(
            label,
            [
                "決済日", "支払日", "支払い日", "領収日", "注文日", "購入日", "利用日", "datepaid", "paidon", "orderdate",
                "orderplaced", "paymentdate",
            ])
        {
            return 100
        }
        if contains(label, ["請求日", "発行日", "作成日", "見積日", "納品日", "invoicedate", "dateofissue"]) { return 80 }
        return contains(label, ["日付", "date"]) ? 60 : nil
    }

    // MARK: 種類

    private static func kind(in lines: [String]) -> DocumentKind? {
        // 「適格請求書発行事業者の登録番号」は、領収書にも書いてある
        let lines = lines.filter { !contains(compact($0), ["適格請求書", "登録番号"]) }
        let titles = lines.filter { compact($0).count <= 14 }
        return titles.lazy.compactMap(DocumentKind.init(in:)).first
            ?? lines.lazy.compactMap(DocumentKind.init(in:)).first
    }

    private static func contains(_ text: String, _ words: [String]) -> Bool {
        words.contains { text.contains($0) }
    }
}

/// 「請　求　書」のように、間を空けた言葉も見つけられる形
private func compact(_ text: some StringProtocol) -> String {
    NameText.canonical(text).lowercased().filter { !$0.isWhitespace }
}
