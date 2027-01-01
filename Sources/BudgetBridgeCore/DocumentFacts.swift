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

    /// `請求.pdf` や `見積依頼.pdf` のように、種類までは決められない名前に使われる言葉。
    ///
    /// `words` には足さない。書類の「ご請求金額」まで、種類の書かれた見出しと読んでしまう
    private static let stems = ["見積", "納品", "請求", "領収"]

    /// 手続きの書類らしい名前か
    static func isLikely(fileName: String) -> Bool {
        if DocumentKind(in: fileName) != nil { return true }
        let name = compact(fileName)
        return stems.contains { name.contains($0) }
    }
}

/// 書類の文字から、規則で見つけた候補。確からしい順に並べる
public struct DocumentFacts: Hashable, Sendable {
    /// 日付と、それが何の日かを表す言葉
    public struct DatedLabel: Hashable, Sendable {
        public let date: CalendarDate
        /// すぐ前に書かれた「支払日」など。日付の意味が分かる言葉が無ければ `nil`
        public let label: String?
    }

    /// 円の金額
    public let amounts: [Int]
    public let foreignAmounts: [ForeignAmount]
    public let datedLabels: [DatedLabel]
    /// 取引の日付とみてよい、ただ 1 つの日付。決めきれなければ `nil`
    public let decisiveDate: CalendarDate?
    public let kind: DocumentKind?
    /// 請求書や領収書らしいか。種類の言葉があるか、合計と日付の両方があるもの
    ///
    /// 写真は、品物や値札を撮ったものかもしれないので、値を使う前に確かめる
    public let isLikelyDocument: Bool
    /// 「請求書番号」のような言葉が付いた番号。書かれた順
    public let labeledInvoiceNumbers: [String]
    /// 請求書にある、何の番号か分からないもの
    public let unlabeledInvoiceNumbers: [String]

    public var dates: [CalendarDate] { datedLabels.map(\.date) }

    /// - Parameter lines: 上から順の行。左右に並んだ文字は 1 行にまとめておく
    public init(lines: [String]) {
        let lines = lines.map(NameText.canonical).filter { !$0.isEmpty }
        let foreign = Self.ranked(
            in: lines, values: Self.foreign, score: Self.amountScore, isBefore: { $0.value > $1.value })
        foreignAmounts = foreign.map(\.value)
        // 外貨の書類では、単位の無い数を円とみなさない
        let yen = Self.ranked(
            in: lines, values: { Self.yen(in: $0, allowsBare: foreign.isEmpty) }, score: Self.amountScore,
            isBefore: { $0 > $1 })
        amounts = yen.map(\.value)
        let dates = Self.ranked(in: lines, values: Self.dates, score: Self.dateScore, isBefore: nil)
        datedLabels = dates.map { DatedLabel(date: $0.value, label: $0.label) }
        let strongest = dates.filter { $0.score == dates.first?.score }
        decisiveDate =
            strongest.count == 1 && strongest[0].score >= Self.meaningful ? strongest[0].value : nil
        kind = Self.kind(in: lines)
        let strongestAmount = max(yen.first?.score ?? 0, foreign.first?.score ?? 0)
        isLikelyDocument = kind != nil || (strongestAmount >= Self.total && !dates.isEmpty)
        let numbers = InvoiceNumbers(lines: lines)
        labeledInvoiceNumbers = numbers.labeled
        unlabeledInvoiceNumbers = kind == .invoice ? numbers.unlabeled : []
    }

    private struct Found<Value> {
        let value: Value
        let range: Range<String.Index>
    }

    private struct Ranked<Value> {
        let value: Value
        let score: Int
        /// 確からしさを決めた言葉
        let label: String?
    }

    /// 値のすぐ前にある言葉で、確からしさを決める。
    ///
    /// 言葉だけの行があれば、2 行先までにある、言葉の付いていない値のものとみなす。
    ///
    /// - Parameter isBefore: 確からしさが同じときの順。`nil` なら書かれた順
    private static func ranked<Value: Hashable>(
        in lines: [String], values: (String) -> [Found<Value>], score: (String) -> Int?,
        isBefore: ((Value, Value) -> Bool)?
    ) -> [Ranked<Value>] {
        var best: [Value: (score: Int, order: Int, label: String?)] = [:]
        var pending: (score: Int, line: Int, text: Substring)?
        for (index, line) in lines.enumerated() {
            var start = line.startIndex
            for found in values(line) {
                var text = line[start..<found.range.lowerBound]
                var points = score(compact(text))
                if points == nil, let label = pending, index - label.line <= 2 {
                    (points, text) = (label.score, label.text)
                }
                pending = nil
                start = found.range.upperBound
                let new = (
                    score: points ?? unlabeled, order: best[found.value]?.order ?? best.count,
                    label: points.map { words(in: text, scoring: $0, by: score) }
                )
                if new.score > best[found.value]?.score ?? -1 { best[found.value] = new }
            }
            if let label = score(compact(line[start...])) { pending = (label, index, line[start...]) }
        }
        return best.sorted { lhs, rhs in
            if lhs.value.score != rhs.value.score { return lhs.value.score > rhs.value.score }
            return isBefore?(lhs.key, rhs.key) ?? (lhs.value.order < rhs.value.order)
        }.map { Ranked(value: $0.key, score: $0.value.score, label: $0.value.label) }
    }

    /// `請求番号 0001 請求日:` なら `請求日`。同じ確からしさになる、後ろのいちばん短い言葉
    private static func words(in text: Substring, scoring points: Int, by score: (String) -> Int?) -> String {
        let words = text.split(whereSeparator: \.isWhitespace)
        let start = words.indices.last { score(compact(words[$0...].joined())) == points } ?? 0
        let edges = CharacterSet.punctuationCharacters.union(.whitespaces)
        return words[start...].joined(separator: " ").trimmingCharacters(in: edges)
    }

    private static let unlabeled = 20
    /// 「日付」や「請求日」のような、取引の日付とみてよい言葉の確からしさ
    private static let meaningful = 60
    /// 「合計」のような、書類の全体の額を表す言葉の確からしさ
    private static let total = 60

    // MARK: 金額

    /// 文字認識では `¥` が `\` になることがある
    nonisolated(unsafe) private static let yenPattern =
        /(?:[¥\\]|JPY) ?(?<a>[0-9]{1,3}(?:, ?[0-9]{3})+|[0-9]+)|(?<b>[0-9]{1,3}(?:, ?[0-9]{3})+|[0-9]+) ?(?:円|JPY)|(?<c>[0-9]{1,3}(?:,[0-9]{3})+)(?![0-9]|[.,][0-9])/

    /// - Parameter allowsBare: `12,800` のような、単位の無い数も読むか
    private static func yen(in line: String, allowsBare: Bool) -> [Found<Int>] {
        return line.matches(of: yenPattern).compactMap { match in
            guard !isNegative(at: match.range, in: line),
                let digits = match.output.a ?? match.output.b ?? (allowsBare ? match.output.c : nil),
                let value = Int(digits.filter(\.isDigit)), value > 0
            else { return nil }
            return Found(value: value, range: match.range)
        }
    }

    // 通貨は ForeignAmount が読めるもの。`TEL 120 USD` の `TEL` を通貨の位置に取らないよう、列挙する
    nonisolated(unsafe) private static let marked =
        /(?<mark>US\$|[$€£]|USD|EUR|GBP|AUD|CAD|CHF|CNY|HKD|KRW|SGD|TWD) ?(?<number>[0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?|[0-9]+(?:\.[0-9]+)?)(?![0-9]|[.,][0-9])/
    nonisolated(unsafe) private static let followed =
        /(?<number>[0-9]{1,3}(?:,[0-9]{3})+(?:\.[0-9]+)?|[0-9]+(?:\.[0-9]+)?) ?(?<unit>USD|EUR|GBP|AUD|CAD|CHF|CNY|HKD|KRW|SGD|TWD|ドル|ユーロ|ポンド)(?![A-Za-z])/

    /// `$120` `US$120` `120.50 USD` `USD 120` を読む。`HK$` のような、米ドルではない `$` は読まない
    private static func foreign(in line: String) -> [Found<ForeignAmount>] {
        var found: [Found<ForeignAmount>] = []
        func add(_ text: String, at range: Range<String.Index>) {
            guard !isNegative(at: range, in: line), let value = ForeignAmount(text: text), value.value > 0,
                !found.contains(where: { $0.range.overlaps(range) })
            else { return }
            found.append(Found(value: value, range: range))
        }
        for match in line.matches(of: marked) {
            guard line[..<match.range.lowerBound].last?.isLetter != true else { continue }
            let isSymbol = match.mark.count == 1 || match.mark == "US$"
            add(
                isSymbol ? "\(match.mark.suffix(1))\(match.number)" : "\(match.number)\(match.mark)",
                at: match.range)
        }
        for match in line.matches(of: followed) {
            // `1.234,56 EUR` の `56 EUR` だけを読まない
            let before = line[..<match.range.lowerBound].last
            guard before != ".", before != ",", before?.isDigit != true else { continue }
            add("\(match.number)\(match.unit)", at: match.range)
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    /// 値引きや返金は、払った金額ではない
    private static func isNegative(at range: Range<String.Index>, in line: String) -> Bool {
        ["-", "▲", "△", "−"].contains(line[..<range.lowerBound].last { !$0.isWhitespace })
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
        if contains(label, ["合計", "total"]) { return total }
        return contains(label, ["金額", "amount"]) ? 30 : nil
    }

    // MARK: 日付

    nonisolated(unsafe) private static let yearFirst =
        /(20[0-9]{2}) ?[年\/.\-] ?([0-9]{1,2}) ?[月\/.\-] ?([0-9]{1,2})(?![0-9])/
    nonisolated(unsafe) private static let japaneseYear =
        /(?:令和|R) ?([0-9]{1,2}|元) ?[年\/.\-] ?([0-9]{1,2}) ?[月\/.\-] ?([0-9]{1,2})(?![0-9])/
    /// `Dec 22, 2026`
    nonisolated(unsafe) private static let monthFirst = /([A-Za-z]{3,9})\.? ([0-9]{1,2}),? (20[0-9]{2})/
    /// `22 Dec 2026`
    nonisolated(unsafe) private static let dayFirst = /([0-9]{1,2}) ([A-Za-z]{3,9})\.?,? (20[0-9]{2})/

    private static func dates(in line: String) -> [Found<CalendarDate>] {
        var found: [Found<CalendarDate>] = []
        func add(_ year: Int?, _ month: Int?, _ day: Int?, at range: Range<String.Index>) {
            guard let year, let month, let day,
                let date = CalendarDate(year: year, month: month, day: day)
            else { return }
            found.append(Found(value: date, range: range))
        }
        for match in line.matches(of: yearFirst) {
            add(Int(match.1), Int(match.2), Int(match.3), at: match.range)
        }
        for match in line.matches(of: japaneseYear) {
            let year = match.1 == "元" ? 1 : Int(match.1)
            add(year.map { $0 + 2018 }, Int(match.2), Int(match.3), at: match.range)
        }
        for match in line.matches(of: monthFirst) {
            add(Int(match.3), month(match.1), Int(match.2), at: match.range)
        }
        for match in line.matches(of: dayFirst) {
            add(Int(match.3), month(match.2), Int(match.1), at: match.range)
        }
        return found.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private static func month(_ name: Substring) -> Int? {
        let names = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        return names.firstIndex { name.lowercased().hasPrefix($0) }.map { $0 + 1 }
    }

    /// 取引の日付は決済日。請求書払いでは請求書の日付を使う (docs/folder-format.md)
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
