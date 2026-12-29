/// 予算か支出の種別を見分けるための色。RGB の値だけを持つ
public struct BudgetColor: Hashable, Sendable {
    public let red: UInt8
    public let green: UInt8
    public let blue: UInt8

    public init(red: UInt8, green: UInt8, blue: UInt8) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    /// `#1E90FF` の形。メモにはこの形で残すので、変えない
    public var code: String {
        "#"
            + [red, green, blue].map { value in
                let digits = String(value, radix: 16, uppercase: true)
                return digits.count == 1 ? "0" + digits : digits
            }.joined()
    }

    /// `code` の形でなければ `nil`
    public init?(code: String) {
        let digits = Array(code.utf8.dropFirst())
        guard code.utf8.first == UInt8(ascii: "#"), digits.count == 6 else { return nil }
        let values = stride(from: 0, to: 6, by: 2).compactMap { index -> UInt8? in
            // `UInt8(_:radix:)` は `+F` も読む
            guard digits[index] != UInt8(ascii: "+") else { return nil }
            return UInt8(String(decoding: digits[index...index + 1], as: UTF8.self), radix: 16)
        }
        guard values.count == 3 else { return nil }
        self.init(red: values[0], green: values[1], blue: values[2])
    }

    /// 用意してある色と、その名前
    public struct Preset: Hashable, Sendable {
        public let name: String
        public let color: BudgetColor

        fileprivate init(_ name: String, _ red: UInt8, _ green: UInt8, _ blue: UInt8) {
            self.name = name
            color = BudgetColor(red: red, green: green, blue: blue)
        }
    }

    /// 明るい画面でも暗い画面でも見えるよう、白と黒に近い背景のどちらとも、明るさの差が十分にある色だけを選んである。
    /// 前半が明るい 10 色、後半が濃い 10 色
    public static let presets = [
        Preset("ピンク", 235, 80, 112), Preset("オレンジ", 230, 96, 6), Preset("黄土色", 191, 129, 5),
        Preset("からし色", 156, 147, 9), Preset("黄緑", 87, 166, 6), Preset("緑", 4, 169, 122),
        Preset("水色", 6, 160, 186), Preset("青", 44, 142, 254), Preset("紫", 154, 113, 245),
        Preset("赤紫", 215, 87, 179),
        Preset("赤", 193, 48, 69), Preset("茶色", 173, 80, 2), Preset("灰色", 118, 118, 124),
        Preset("オリーブ", 113, 117, 5), Preset("深緑", 5, 134, 35), Preset("青緑", 6, 128, 118),
        Preset("藍色", 2, 120, 167), Preset("紺色", 67, 99, 214), Preset("すみれ色", 129, 78, 198),
        Preset("ぶどう色", 180, 55, 137),
    ]
}

extension BudgetColor {
    /// 予算の `メモ.txt` に色を書く項目
    public static let itemName = "色"

    /// 予算のメモに書いてある色 (docs/decisions/0216)。書いていないか、色として読めなければ `nil`
    ///
    /// 2 つ以上あれば、初めの 1 つを使う
    public init?(memo: BudgetMemo?) {
        guard case .text(let text) = memo, let color = Self.written(in: Memo(text: text), as: Self.itemName)
        else { return nil }
        self = color
    }

    /// 色だけを変えたメモ。変わらなければ `nil`。
    ///
    /// ほかの行と文章は、書かれたまま残す。色として読めない `色: 青` のような行は、人が別の意味で書いたものとみなして触れない
    ///
    /// - Parameters:
    ///   - color: `nil` なら、色を外す
    ///   - text: 今のメモ。ファイルが無ければ `nil`
    ///   - name: 色を書く項目。項目名として書けるものだけを渡す
    public static func newMemo(
        _ color: BudgetColor?, in text: String?, as name: String = itemName
    ) -> String? {
        var memo = Memo(text: text ?? "")
        guard written(in: memo, as: name) != color else { return nil }
        var unwanted = memo.lines.indices.filter { Self.color(memo.lines[$0], as: name) != nil }
        if let color {
            if !unwanted.isEmpty {
                memo.setValue(color.code, at: unwanted.removeFirst())
            } else if let empty = memo.lines.firstIndex(where: {
                isItem($0, named: name) && $0.value.isEmpty
            }) {
                memo.setValue(color.code, at: empty)
            } else {
                guard memo.addItem(named: name) else { return nil }
                memo.setValue(color.code, at: memo.lines.count - 1)
            }
        }
        for index in unwanted.reversed() {
            var rest = memo
            rest.removeItem(at: index)
            // 項目が 1 つも無くなると、後ろの文章が項目として読まれることがある。そのときは、項目を空にして残す
            if memo.lines.count(where: { $0.name != nil }) == 1, !rest.lines.isEmpty {
                memo.setValue("", at: index)
            } else {
                memo = rest
            }
        }
        return memo.text
    }

    private static func written(in memo: Memo, as name: String) -> BudgetColor? {
        memo.lines.lazy.compactMap { color($0, as: name) }.first
    }

    private static func color(_ line: Memo.Line, as name: String) -> BudgetColor? {
        isItem(line, named: name) ? BudgetColor(code: NameText.canonical(line.value)) : nil
    }

    private static func isItem(_ line: Memo.Line, named name: String) -> Bool {
        line.name.map(NameText.canonical) == NameText.canonical(name)
    }
}

extension Ledger {
    /// 予算に付けた色。付けていない予算は入れない
    public var budgetColors: [FolderPath: BudgetColor] {
        budgetMemos.compactMapValues { BudgetColor(memo: $0) }
    }
}

/// 予算の色を選ぶ途中の入力
public struct BudgetColorEdit: Hashable, Sendable, Identifiable {
    public let budget: FolderPath
    public let budgetName: String
    public var input: ColorInput

    public init(_ budget: Budget, color: BudgetColor?) {
        self.budget = budget.path
        budgetName = budget.name
        input = ColorInput(color)
    }

    public var id: FolderPath { budget }
}

/// 色を 1 つ決める途中の入力。3 つとも空なら、色を付けない
public struct ColorInput: Hashable, Sendable {
    public enum Channel: CaseIterable, Hashable, Sendable {
        case red, green, blue

        public var name: String {
            switch self {
            case .red: "赤 (R)"
            case .green: "緑 (G)"
            case .blue: "青 (B)"
            }
        }
    }

    public enum Problem: Error, Hashable {
        /// 入れた値のほかに、まだ空の欄がある
        case unfilled
        case outOfRange(Channel)

        public var message: String {
            switch self {
            case .unfilled: "赤・緑・青の 3 つとも入れてください"
            case .outOfRange(let channel): "\(channel.name) は、0〜255 の数で入れてください"
            }
        }
    }

    private var texts: [Channel: String] = [:]

    public init(_ color: BudgetColor?) { choose(color) }

    /// 打った文字
    public subscript(channel: Channel) -> String {
        get { texts[channel] ?? "" }
        set { texts[channel] = newValue }
    }

    /// 欄の中身を、この色の値にする。`nil` なら空にする
    public mutating func choose(_ color: BudgetColor?) {
        texts = color.map { [.red: "\($0.red)", .green: "\($0.green)", .blue: "\($0.blue)"] } ?? [:]
    }

    /// つまみの位置。空か、読めなければ 0
    public func level(of channel: Channel) -> UInt8 { Self.value(self[channel]) ?? 0 }

    /// つまみを動かす。空の欄は 0 で埋め、そのまま色として使えるようにする
    public mutating func setLevel(_ level: UInt8, of channel: Channel) {
        for other in Channel.allCases where Self.isEmpty(self[other]) { self[other] = "0" }
        self[channel] = "\(level)"
    }

    /// 決まった色。付けないなら `nil`
    public func color() throws(Problem) -> BudgetColor? {
        let filled = Channel.allCases.filter { !Self.isEmpty(self[$0]) }
        if filled.isEmpty { return nil }
        for channel in filled where Self.value(self[channel]) == nil { throw .outOfRange(channel) }
        guard filled.count == Channel.allCases.count else { throw .unfilled }
        return BudgetColor(red: level(of: .red), green: level(of: .green), blue: level(of: .blue))
    }

    private static func isEmpty(_ text: String) -> Bool { NameText.canonical(text).isEmpty }

    /// 全角の数字も読む
    private static func value(_ text: String) -> UInt8? {
        let digits = NameText.canonical(text)
        return digits.allSatisfy(\.isDigit) ? UInt8(digits) : nil
    }
}
