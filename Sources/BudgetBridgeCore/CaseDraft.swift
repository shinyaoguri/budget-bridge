import Foundation

/// 取引の内容を直している途中の入力。打たれた文字をそのまま持ち、名前にできるかはその都度調べる。
public struct CaseDraft: Hashable, Sendable {
    public var date = ""
    public var title = ""
    /// 円の金額。名前に `約` が付いていれば、`約12800円` のまま持つ
    public var amount = ""
    public var foreignAmount = ""
    /// 空白で区切る。`#` は付けても付けなくてもよい
    public var labels = ""
    /// 複製の印が付いているが、複製ではないと人が確かめた
    public var isConfirmedNotCopy = false

    /// 今の名前にあり、どれか決められない円の金額
    public let amountChoices: [Amount]
    /// 今の名前にあり、どれか決められない外貨の金額
    public let foreignChoices: [ForeignAmount]
    /// `12800` のように、件名の終わりにあって金額か決められないもの
    private let unclearAmount: String?
    /// 複製の印が付いているか
    public let looksCopied: Bool

    /// 何も書かれていないところから始める
    public init() { self.init(folderName: "") }

    /// 今の名前を読んだところから始める。決めきれないところは、空か、書かれたままにする
    public init(folderName: String) {
        let reading = CaseName.read(folderName)
        var amountChoices: [Amount] = []
        var foreignChoices: [ForeignAmount] = []
        var unclearAmount: String?
        var impossibleDate: String?
        for issue in reading.issues {
            switch issue {
            case .multipleAmounts(let amounts): amountChoices = amounts
            case .multipleForeignAmounts(let amounts): foreignChoices = amounts
            case .unclearAmount(let text):
                unclearAmount = text
                amountChoices = Self.readAmount(text).map { [$0] } ?? []
            case .impossibleDate(let text): impossibleDate = text
            case .missingTitle, .possibleCopy, .reserved: break
            }
        }
        self.amountChoices = amountChoices
        self.foreignChoices = foreignChoices
        self.unclearAmount = unclearAmount
        looksCopied = reading.issues.contains(.possibleCopy)

        let name = reading.name
        title = name.title
        date = name.date?.text ?? ""
        if let impossibleDate {
            // 件名の始めに残っているので、日付の欄へ移して直してもらう
            date = impossibleDate
            title = String(title.dropFirst(impossibleDate.count).drop { $0 == "_" || $0.isWhitespace })
        }
        if let amount = name.amount { set(amount) }
        foreignAmount = name.foreignAmount?.text ?? ""
        labels = name.labels.joined(separator: " ")
    }

    /// 決められなかった金額を、これに決める
    public mutating func choose(_ choice: Amount) {
        set(choice)
        if let unclearAmount, title.hasSuffix("_" + unclearAmount) {
            title = String(title.dropLast(unclearAmount.count + 1))
        }
    }

    public mutating func choose(_ choice: ForeignAmount) { foreignAmount = choice.text }

    private mutating func set(_ value: Amount) {
        amount = value.text
    }

    public var labelList: [String] {
        labels.split(whereSeparator: \.isWhitespace)
            .map { String($0.first == "#" || $0.first == "＃" ? $0.dropFirst() : $0) }
            .filter { !$0.isEmpty }
    }

    /// 付いていれば外し、無ければ後ろに足す
    public mutating func toggleLabel(_ label: String) {
        var list = labelList
        if list.contains(label) { list.removeAll { $0 == label } } else { list.append(label) }
        labels = list.joined(separator: " ")
    }

    /// この内容を表す標準の形のフォルダ名
    public func folderName() throws(CaseDraftProblem) -> String {
        guard !looksCopied || isConfirmedNotCopy else { throw .undecidedCopy }
        let name = CaseName(
            date: try readDate(), title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            foreignAmount: try readForeignAmount(), amount: try readAmount(), labels: labelList)
        do { return try name.standardFolderName() } catch { throw .name(error) }
    }

    /// 円の合計。読めなければ `nil`
    public var yen: Int? { (try? readAmount())?.yen }

    /// 金額に `約` が付いているか
    public var isApproximate: Bool { (try? readAmount())?.isApproximate == true }

    /// 欄にある日付。空か、日付として読めなければ `nil`
    public var day: CalendarDate? { try? readDate() }

    private func readDate() throws(CaseDraftProblem) -> CalendarDate? {
        guard !Self.isBlank(date) else { return nil }
        // 日付の欄なので、ほかの意味に取り違えるおそれは無い
        switch CalendarDate.read(NameText.canonical(date).replacingOccurrences(of: "/", with: "-")) {
        case .date(let date): return date
        case .impossible: throw .impossibleDate
        case .notDate: throw .unreadableDate
        }
    }

    private func readAmount() throws(CaseDraftProblem) -> Amount? {
        guard !Self.isBlank(amount) else {
            guard amountChoices.isEmpty || unclearAmount != nil else { throw .undecidedAmount }
            return nil
        }
        guard let read = Self.readAmount(amount) else { throw .unreadableAmount }
        return read
    }

    private func readForeignAmount() throws(CaseDraftProblem) -> ForeignAmount? {
        guard !Self.isBlank(foreignAmount) else {
            guard foreignChoices.isEmpty else { throw .undecidedForeignAmount }
            return nil
        }
        guard let read = ForeignAmount(text: foreignAmount) else { throw .unreadableForeignAmount }
        return read
    }

    /// 円の欄に打たれたものなので、最後の `円` は省いてもよい
    private static func readAmount(_ text: String) -> Amount? {
        Amount(text: text) ?? Amount(text: text + "円")
    }

    private static func isBlank(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }
}

/// 入力を名前にできない理由。
public enum CaseDraftProblem: Error, Hashable, Sendable {
    /// 複製の印があり、複製ではないことをまだ確かめていない
    case undecidedCopy
    /// 円の金額が 2 つ以上あり、まだ決めていない
    case undecidedAmount
    case undecidedForeignAmount
    case unreadableDate
    /// 暦に無い日付
    case impossibleDate
    case unreadableAmount
    case unreadableForeignAmount
    case name(CaseNameProblem)
}
