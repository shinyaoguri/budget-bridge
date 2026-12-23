import Foundation

/// 案件に入れる書類から読めた値を、入力欄に入れる案にまとめたもの
///
/// 決めきれないものは入れず、候補として並べる。
public struct DocumentProposal: Hashable, Sendable {
    /// 書類 1 つから分かったこと
    public struct Source: Hashable, Sendable {
        public var kind: DocumentKind?
        public var facts: DocumentFacts
        /// 内蔵モデルの案
        public var title: String?

        public init(kind: DocumentKind?, facts: DocumentFacts, title: String? = nil) {
            self.kind = kind
            self.facts = facts
            self.title = title
        }
    }

    /// 候補のうち、人が選んだもの
    public enum Choice: Hashable, Sendable {
        case date(CalendarDate)
        case amount(Amount)
        case foreignAmount(ForeignAmount)
    }

    public private(set) var title: String?
    public private(set) var date: CalendarDate?
    public private(set) var amount: Amount?
    public private(set) var foreignAmount: ForeignAmount?

    /// 確からしい順
    public private(set) var dates: [DocumentFacts.DatedLabel] = []
    public private(set) var amounts: [Amount] = []
    public private(set) var foreignAmounts: [ForeignAmount] = []

    public var isEmpty: Bool {
        title == nil && dates.isEmpty && amounts.isEmpty && foreignAmounts.isEmpty
    }

    /// これより後ろに正しいものがあることは、まれだった (#27)
    private static let maxChoices = 5

    public init(_ sources: [Source] = []) {
        let sources = Self.inPriority(sources, kind: \.kind)
        title = sources.lazy.compactMap { $0.title.flatMap(Self.usable) }.first

        // 決めきれないからといって、優先の低い書類の日付は使わない。領収書と請求書では、日付の意味が違う
        date = sources.first { !$0.facts.datedLabels.isEmpty }?.facts.decisiveDate
        if let main = sources.first(where: { !$0.facts.amounts.isEmpty || !$0.facts.foreignAmounts.isEmpty })
        {
            amount = Self.amounts(of: main).first
            if amount == nil { foreignAmount = main.facts.foreignAmounts.first }
        }

        dates = Self.firsts(sources.flatMap(\.facts.datedLabels), by: \.date)
        amounts = Self.firsts(sources.flatMap(Self.amounts), by: \.yen)
        foreignAmounts = Self.firsts(sources.flatMap(\.facts.foreignAmounts), by: \.self)
    }

    /// 払ったことが確かな書類から順に並べる。同じ種類なら、元の順
    public static func inPriority<Item>(_ items: [Item], kind: (Item) -> DocumentKind?) -> [Item] {
        let order: [DocumentKind?] = [.receipt, .invoice, .deliveryNote, .quotation, nil]
        return order.flatMap { wanted in items.filter { kind($0) == wanted } }
    }

    /// 見積書の金額は、まだ確定していない
    private static func amounts(of source: Source) -> [Amount] {
        source.facts.amounts.compactMap { Amount(parts: [$0], isApproximate: source.kind == .quotation) }
    }

    private static func firsts<Value, Key: Hashable>(_ values: [Value], by key: (Value) -> Key) -> [Value] {
        var seen: Set<Key> = []
        return Array(values.filter { seen.insert(key($0)).inserted }.prefix(maxChoices))
    }

    /// 件名に使える形に直す。直しても使えなければ `nil`
    ///
    /// `_` は項目の区切りなので、件名に残すと別の項目として読まれることがある。
    public static func usable(_ title: String) -> String? {
        let words = title.split { $0.isWhitespace || $0 == "_" || $0 == "＿" || $0 == ":" }
        let title = words.joined(separator: " ")
        return CaseName(title: title).folderName == nil ? nil : title
    }
}

/// 読めた値を入力欄に入れる。人が触った欄を覚えておき、後から読めた値で変えない
///
/// 入力が変わるたびに `notice` を呼ぶこと。
struct DraftFiller: Sendable {
    private enum Field: CaseIterable {
        case title, date, amount, foreignAmount
    }

    /// こちらで最後に入れた内容。これと違う欄は、人が触ったもの
    private var filled = CaseDraft()
    private var touched: Set<Field> = []

    /// 元の値に打ち直しても、触ったことは忘れない
    mutating func notice(_ draft: CaseDraft) {
        for field in Field.allCases where !Self.isSame(field, draft, filled) { touched.insert(field) }
    }

    mutating func filling(_ draft: CaseDraft, with proposal: DocumentProposal) -> CaseDraft {
        var draft = draft
        if !touched.contains(.title) { draft.title = proposal.title ?? "" }
        if !touched.contains(.date) { draft.date = proposal.date?.text ?? "" }
        if !touched.contains(.amount) {
            draft.amount = ""
            draft.isApproximate = false
            if let amount = proposal.amount { draft.choose(amount) }
        }
        if !touched.contains(.foreignAmount) { draft.foreignAmount = proposal.foreignAmount?.text ?? "" }
        filled = draft
        return draft
    }

    mutating func choosing(_ choice: DocumentProposal.Choice, in draft: CaseDraft) -> CaseDraft {
        var draft = draft
        switch choice {
        case .date(let date):
            draft.date = date.text
            touched.insert(.date)
        case .amount(let amount):
            draft.choose(amount)
            touched.insert(.amount)
        case .foreignAmount(let amount):
            draft.choose(amount)
            touched.insert(.foreignAmount)
        }
        return draft
    }

    private static func isSame(_ field: Field, _ lhs: CaseDraft, _ rhs: CaseDraft) -> Bool {
        switch field {
        case .title: lhs.title == rhs.title
        case .date: lhs.date == rhs.date
        case .amount: lhs.amount == rhs.amount && lhs.isApproximate == rhs.isApproximate
        case .foreignAmount: lhs.foreignAmount == rhs.foreignAmount
        }
    }
}
