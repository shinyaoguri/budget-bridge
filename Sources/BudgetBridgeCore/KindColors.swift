/// 支出の種別に選んだ色 (docs/decisions/0241)。どの予算でも、同じ名前の種別は同じ色になる。
///
/// ルートの `メモ.txt` に、`旅費の色: #9A71F5` のように、種別ごとの項目として書く。
public struct KindColors: Hashable, Sendable {
    /// 種別の名前の後ろに付けて、色を書く項目の名前にする
    private static let suffix = "の色"

    private var colors: [String: BudgetColor] = [:]

    /// どの種別にも色を選んでいない
    public init() {}

    public init(memo: BudgetMemo?) {
        guard case .text(let text) = memo else { return }
        for line in Memo(text: text).lines {
            guard let name = line.name.map(NameText.canonical), name.hasSuffix(Self.suffix),
                let color = BudgetColor(code: NameText.canonical(line.value))
            else { continue }
            let kind = String(name.dropLast(Self.suffix.count))
            // 予算の色と同じく、初めの 1 つを使う
            if colors[kind] == nil { colors[kind] = color }
        }
    }

    /// 選んでいなければ `nil`。標準の色で出す
    public subscript(kind: String) -> BudgetColor? { colors[NameText.canonical(kind)] }

    struct Change: Hashable {
        let kind: String
        /// `nil` なら、標準の色に戻す
        let color: BudgetColor?
    }

    /// 色を変えたメモ。変わらなければ `nil`。ほかの行と文章は、書かれたまま残す
    ///
    /// - Parameter text: 今のメモ。ファイルが無ければ `nil`
    static func newMemo(_ changes: [Change], in text: String?) -> String? {
        var result: String?
        for change in changes {
            result =
                BudgetColor.newMemo(change.color, in: result ?? text, as: change.kind + suffix) ?? result
        }
        return result
    }
}

extension Ledger {
    /// 種別に選んだ色。メモを読めていなければ、何も選んでいないものとする
    public var kindColors: KindColors { KindColors(memo: rootMemo) }
}
