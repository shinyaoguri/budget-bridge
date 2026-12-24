import Foundation

/// 案件に入れる書類から読めた値を、入力欄に入れる案にまとめたもの
///
/// 決めきれないものは入れず、候補として並べる。
public struct DocumentProposal: Hashable, Sendable {
    /// 書類 1 つから分かったこと
    public struct Source: Hashable, Sendable {
        public var kind: DocumentKind?
        public var facts: DocumentFacts
        /// 内蔵モデルの案。まだ頼んでいなければ `nil`、作れなければ空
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
        case invoiceNumber(String)
    }

    public private(set) var title: String?
    public private(set) var date: CalendarDate?
    public private(set) var amount: Amount?
    public private(set) var foreignAmount: ForeignAmount?
    /// 言葉の付いた番号が、書類の全体で 1 つに決まるときだけ
    public private(set) var invoiceNumber: String?

    /// 確からしい順
    public private(set) var dates: [DocumentFacts.DatedLabel] = []
    public private(set) var amounts: [Amount] = []
    public private(set) var foreignAmounts: [ForeignAmount] = []
    public private(set) var invoiceNumbers: [String] = []

    public var isEmpty: Bool {
        title == nil && dates.isEmpty && amounts.isEmpty && foreignAmounts.isEmpty
            && invoiceNumbers.isEmpty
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

        let labeled = Self.firsts(sources.flatMap(\.facts.labeledInvoiceNumbers), by: \.self)
        invoiceNumber = labeled.count == 1 ? labeled[0] : nil
        invoiceNumbers = Self.firsts(
            labeled + sources.flatMap(\.facts.unlabeledInvoiceNumbers), by: \.self)
    }

    /// すでにある値と食い違う項目だけを残す。値の無い項目の候補は、すべて残す
    ///
    /// 金額は、いちばん確からしいものと比べる。小計とだけ合っていることに、気付けるようにするため。
    func differing(from draft: CaseDraft) -> DocumentProposal {
        var rest = self
        // 件名の案は毎回言い回しが違うので、食い違いとはみなさない
        if !draft.title.allSatisfy(\.isWhitespace) { rest.title = nil }
        if date.map({ $0.text == draft.date }) ?? dates.contains(where: { $0.date.text == draft.date }) {
            rest.dates = []
        }
        // 同じ額でも、名前に `約` が残っていれば並べる。選ぶと外れる
        if let amount, amount.yen == draft.yen, !draft.isApproximate {
            rest.amounts = []
        }
        if foreignAmount.map({ $0.text == draft.foreignAmount })
            ?? foreignAmounts.contains(where: { $0.text == draft.foreignAmount })
        {
            rest.foreignAmounts = []
        }
        return rest
    }

    /// すでにある請求書番号と食い違わなければ、番号の候補を除く
    ///
    /// - Parameter written: 書かれている番号。空白や読点で区切って、いくつか書いてあることもある
    func differing(fromInvoiceNumber written: String) -> DocumentProposal {
        let written = NameText.canonical(written).split { $0.isWhitespace || [",", "、"].contains($0) }
            .map(String.init)
        var rest = self
        if invoiceNumber.map(written.contains) ?? invoiceNumbers.contains(where: written.contains) {
            rest.invoiceNumbers = []
        }
        return rest
    }

    /// 払ったことが確かな書類から順に並べる。同じ種類なら、元の順
    public static func inPriority<Item>(_ items: [Item], kind: (Item) -> DocumentKind?) -> [Item] {
        let order: [DocumentKind?] = [.receipt, .invoice, .deliveryNote, .quotation, nil]
        return order.flatMap { wanted in items.filter { kind($0) == wanted } }
    }

    /// 次に件名の案を頼む書類。使える案ができるまで、優先する書類から 1 つずつ試す
    ///
    /// 内蔵モデルは 1 つに数秒かかるので、使わない案は頼まない。
    ///
    /// - Parameter source: 書類から分かったこと。まだ読めていなければ `nil`
    /// - Returns: もう頼まなくてよければ `nil`
    public static func nextToTitle<Item>(_ items: [Item], source: (Item) -> Source?) -> Item? {
        let read = items.compactMap { item in source(item).map { (item: item, source: $0) } }
        let next = inPriority(read, kind: \.source.kind)
            .first { $0.source.title.map { usable($0) != nil } ?? true }
        return next?.source.title == nil ? next?.item : nil
    }

    /// 見積書の金額にも `約` は付けない。まだ確定していないことは、段階で分かる
    private static func amounts(of source: Source) -> [Amount] {
        source.facts.amounts.compactMap { Amount(parts: [$0]) }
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

extension DocumentKind {
    /// 書類の種類。名前から分かればそれを信じ、分からなければ、人の選択、中身の順に見る
    ///
    /// - Parameter chosen: 人が選んだ種類。種類なしを選んだら `.some(nil)`
    public static func of(
        fileName: String, chosen: DocumentKind?? = nil, facts: DocumentFacts?
    ) -> DocumentKind? {
        DocumentKind(in: fileName) ?? chosen ?? facts?.kind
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

    /// 件名の案があれば、欄に入れるか
    var takesTitle: Bool { !touched.contains(.title) }

    init() {}

    /// すでにある値から始める。値のある欄と、どれか決められない欄は、触ったものとみなす
    init(keeping draft: CaseDraft) { rebase(on: draft) }

    /// 入力がこの内容に置き換わる。前に触った欄は、触ったままにする
    mutating func rebase(on draft: CaseDraft) {
        filled = draft
        touched.formUnion(Field.allCases.filter { !Self.isOpen($0, draft) })
    }

    /// 空の欄に、また入れられるようにする
    mutating func reopen(_ draft: CaseDraft) {
        touched.subtract(Field.allCases.filter { Self.isOpen($0, draft) })
    }

    /// 入力がこの内容に戻る。`reopen` するまで、どの欄にも入れない
    mutating func hold(_ draft: CaseDraft) {
        filled = draft
        touched = Set(Field.allCases)
    }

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
        // 名前ではなくメモに書く
        case .invoiceNumber: break
        }
        return draft
    }

    private static func isOpen(_ field: Field, _ draft: CaseDraft) -> Bool {
        switch field {
        case .title: draft.title.allSatisfy(\.isWhitespace)
        case .date: draft.date.allSatisfy(\.isWhitespace)
        case .amount: draft.amount.allSatisfy(\.isWhitespace) && draft.amountChoices.isEmpty
        case .foreignAmount:
            draft.foreignAmount.allSatisfy(\.isWhitespace) && draft.foreignChoices.isEmpty
        }
    }

    private static func isSame(_ field: Field, _ lhs: CaseDraft, _ rhs: CaseDraft) -> Bool {
        switch field {
        case .title: lhs.title == rhs.title
        case .date: lhs.date == rhs.date
        case .amount: lhs.amount == rhs.amount
        case .foreignAmount: lhs.foreignAmount == rhs.foreignAmount
        }
    }
}
