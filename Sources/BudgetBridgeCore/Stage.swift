import Foundation

/// 手続きの段階。`30_発注済` のような、2 桁の番号で始まるフォルダ。
///
/// 番号は並び順だけを決める。`10_(検討中)` のように名前の全体をかっこで囲むと、残額に入れない (docs/decisions/0093)。
/// 手続きが分かれるときは、`30a_発注済` のように番号の後ろの英字で枝を表す (`StageOrder`)。
public struct Stage: Hashable, Sendable {
    public let number: Int
    /// どの枝の段階か。`a`〜`z`。どの案件も通る共通の段階なら `nil`
    public let branch: Character?
    /// 枝の英字と、残額に入れない印のかっこを含まない名前
    public let name: String
    /// 中の案件を残額から引くか
    public let deducts: Bool

    /// 段階のフォルダ名として読めなければ `nil`。
    ///
    /// `30_発注済` のほか、`30 発注済`・`30発注済`・全角の `３０＿発注済` も読む。
    /// `10月分` や `12-22` のような日付・数量は段階とみなさない。
    public init?(folderName: String) {
        let normalized = folderName.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespaces)
        let digits = normalized.prefix(while: \.isDigit)
        guard digits.count == 2, let number = Int(digits), number >= 10
        else { return nil }

        var rest = normalized.dropFirst(2)
        // 名前の始まりの英字と取り違えないように、すぐ後ろに `_` があるときだけ枝とみなす
        if let letter = rest.first, Self.branches.contains(letter), rest.dropFirst().first == "_" {
            branch = letter
            rest = rest.dropFirst()
        } else {
            branch = nil
        }
        guard let next = rest.first else { return nil }
        let name: Substring
        switch next {
        case "_", " ":
            name = rest.dropFirst()
        case "-", ".":
            guard rest.dropFirst().first?.isDigit != true else { return nil }
            name = rest.dropFirst()
        default:
            guard !Self.counters.contains(next) else { return nil }
            name = rest
        }

        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        self.number = number
        (self.name, deducts) = Self.unmarked(trimmed)
    }

    /// 印のかっこの片方が欠けている。引かないつもりかもしれないが、決めきれないので引く
    public var hasUnclosedMark: Bool { Self.isUnclosed(name) }

    /// 印の付け外しと取り違えられない名前か
    static func isPlain(_ name: String) -> Bool { unmarked(name).deducts && !isUnclosed(name) }

    /// 名前の全体を囲むかっこを外す。`発注済(カード)` や `(甲)(乙)` のように、全体を囲んでいなければ印とみなさない
    private static func unmarked(_ name: String) -> (name: String, deducts: Bool) {
        var rest = name
        while let inner = inside(rest) { rest = inner }
        return (rest, rest == name)
    }

    private static func inside(_ name: String) -> String? {
        guard name.first == "(", name.last == ")" else { return nil }
        var depth = 0
        for character in name.dropLast() {
            if character == "(" { depth += 1 } else if character == ")" { depth -= 1 }
            if depth == 0 { return nil }
        }
        let inner = name.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
        return depth == 1 && !inner.isEmpty ? inner : nil
    }

    private static func isUnclosed(_ name: String) -> Bool {
        (name.first == "(" || name.last == ")") && name.count { $0 == "(" } != name.count { $0 == ")" }
    }

    private static func marked(_ name: String, deducts: Bool) -> String { deducts ? name : "(\(name))" }

    /// 並べた順に番号を付けた、段階のフォルダ名。
    ///
    /// 枝は、どれも分岐の始まりの番号から数える。合流する段階は、いちばん長い枝の次にする。
    /// Finder で間に足せるように、9 つまでは 10 ずつ空ける。それより多ければ、2 桁に収まるように詰める。
    ///
    /// - Returns: 2 桁に収まらない数なら `nil`
    public static func folderNames(for stages: [(name: String, branch: Character?, deducts: Bool)])
        -> [String]?
    {
        var positions: [Int] = []
        // 次の共通の段階の位置と、今の分岐の中で、枝ごとに次に来る位置
        var end = 0
        var start = 0
        var ends: [Character: Int] = [:]
        for stage in stages {
            if let branch = stage.branch {
                if ends.isEmpty { start = end }
                let position = ends[branch] ?? start
                positions.append(position)
                ends[branch] = position + 1
                end = max(end, position + 1)
            } else {
                ends = [:]
                positions.append(end)
                end += 1
            }
        }
        guard end <= 90 else { return nil }
        let step = end <= 9 ? 10 : 89 / (end - 1)
        return zip(stages, positions).map { stage, position in
            "\(10 + position * step)\(stage.branch.map(String.init) ?? "")_"
                + marked(stage.name, deducts: stage.deducts)
        }
    }

    /// 番号と枝はそのままで、名前と、残額から引くかどうかだけを変えたフォルダ名
    func folderName(renamedTo name: String, deducts: Bool) -> String {
        "\(number)\(branch.map(String.init) ?? "")_" + Self.marked(name, deducts: deducts)
    }

    /// 枝に使える文字
    private static let branches: ClosedRange<Character> = "a"..."z"

    /// 番号の直後にあれば、段階ではなく日付や数量とみなす文字
    private static let counters: Set<Character> = ["年", "月", "日", "円", "万", "個", "枚", "回", "本", "件", "%"]
}

/// 段階の名前。番号・枝・残額に入れない印が違っても、名前が同じなら同じ段階とみなすときに使う
public struct StageName: Hashable, Sendable {
    public let name: String

    public init(name: String) { self.name = name }
    public init(_ stage: Stage) { self.init(name: stage.name) }
}
