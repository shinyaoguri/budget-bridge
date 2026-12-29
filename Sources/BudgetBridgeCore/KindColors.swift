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

    /// 色を変えたメモ。変わらなければ `nil`。ほかの行と文章は、書かれたまま残す
    ///
    /// - Parameter text: 今のメモ。ファイルが無ければ `nil`
    public static func newMemo(_ changes: [KindColorEdit.Change], in text: String?) -> String? {
        var result: String?
        for change in changes {
            result =
                BudgetColor.newMemo(change.color, in: result ?? text, as: change.kind + suffix) ?? result
        }
        return result
    }

    /// `A:B` のように、項目の名前にすると別の意味に読まれるものは書けない
    static func canWrite(_ kind: String) -> Bool {
        var memo = Memo()
        return memo.addItem(named: kind + suffix)
    }
}

extension Ledger {
    /// 種別に選んだ色。メモを読めていなければ、何も選んでいないものとする
    public var kindColors: KindColors { KindColors(memo: rootMemo) }
}

/// 種別の色を選ぶ途中の入力。選んでいる 1 つを変え、変えた種別だけをまとめて書く
public struct KindColorEdit: Hashable, Sendable, Identifiable {
    public struct Change: Hashable, Sendable {
        public let kind: String
        /// `nil` なら、標準の色に戻す
        public let color: BudgetColor?
    }

    public struct Problem: Error, Hashable {
        public let kind: String
        public let input: ColorInput.Problem

        public var message: String { "「\(kind)」の\(input.message)" }
    }

    /// 予算の種別のうち、色を書けるもの。一覧の順
    public let kinds: [String]
    /// 色を変えている種別
    public var selected: String
    /// 予算の種別の一覧での順番。標準の色を決めるのに使う
    private let positions: [String: Int]
    private let original: KindColors
    private var inputs: [String: ColorInput]

    /// 色を書ける種別が 1 つも無ければ `nil`
    public init?(_ kinds: ExpenseKinds, colors: KindColors) {
        self.kinds = kinds.names.filter(KindColors.canWrite)
        guard let first = self.kinds.first else { return nil }
        selected = first
        original = colors
        positions = Dictionary(uniqueKeysWithValues: zip(kinds.names, kinds.names.indices))
        inputs = Dictionary(uniqueKeysWithValues: self.kinds.map { ($0, ColorInput(colors[$0])) })
    }

    public var id: [String] { kinds }

    /// 予算の種別の一覧で何番目か
    public func position(of kind: String) -> Int { positions[kind] ?? 0 }

    /// 選んでいる種別の入力
    public var input: ColorInput {
        get { inputs[selected] ?? ColorInput(nil) }
        set { inputs[selected] = newValue }
    }

    /// 今の入力での色。標準の色なら `nil`。入力の途中で決まっていなければ、前の色のままにする
    public func color(of kind: String) -> BudgetColor? {
        guard let input = inputs[kind] else { return nil }
        do { return try input.color() } catch { return original[kind] }
    }

    /// 開いたときから変えた種別だけ。ほかの Mac で変えられた、ほかの種別の色を戻さないため
    public func changes() throws(Problem) -> [Change] {
        var changes: [Change] = []
        for kind in kinds {
            let color: BudgetColor?
            do { color = try (inputs[kind] ?? ColorInput(nil)).color() } catch {
                throw Problem(kind: kind, input: error)
            }
            if color != original[kind] { changes.append(Change(kind: kind, color: color)) }
        }
        return changes
    }
}
