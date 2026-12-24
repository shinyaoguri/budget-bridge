import Foundation

/// 手続きの段階。`30_発注済` のような、2 桁の番号で始まるフォルダ。
///
/// 番号は並び順だけを決める。残額から引くかどうかは、予算ごとに名前で決める (`BalanceRules`)。
public struct Stage: Hashable, Sendable {
    public let number: Int
    public let name: String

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

        let rest = normalized.dropFirst(2)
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
        self.name = trimmed
    }

    /// 名前を並べた順に番号を付けた、段階のフォルダ名。
    ///
    /// Finder で間に足せるように、9 個までは 10 ずつ空ける。それより多ければ、2 桁に収まるように詰める。
    ///
    /// - Returns: 2 桁に収まらない数なら `nil`
    public static func folderNames(for names: [String]) -> [String]? {
        guard names.count <= 90 else { return nil }
        let step = names.count <= 9 ? 10 : 89 / (names.count - 1)
        return names.enumerated().map { index, name in "\(10 + index * step)_\(name)" }
    }

    /// 番号の直後にあれば、段階ではなく日付や数量とみなす文字
    private static let counters: Set<Character> = ["年", "月", "日", "円", "万", "個", "枚", "回", "本", "件", "%"]
}
