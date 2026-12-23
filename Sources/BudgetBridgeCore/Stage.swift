import Foundation

/// 手続きの段階。`30_発注済` のような、2 桁の番号で始まるフォルダ。
public struct Stage: Hashable, Sendable {
    /// 番号が決める意味。残額から引くかどうかは、予算ごとに変えられる (`BalanceRules`)。
    public enum Phase: Hashable, Sendable, CaseIterable {
        /// 10 番台。検討中。決めていなければ、残額から引かない
        case considering
        /// 20〜70 番台。手続き中。未確定分として引く
        case inProgress
        /// 80 番台。完了。確定分として引く
        case completed
        /// 90 番台。見送り・中止。決めていなければ、残額から引かない
        case dismissed

        init?(number: Int) {
            switch number {
            case 10...19: self = .considering
            case 20...79: self = .inProgress
            case 80...89: self = .completed
            case 90...99: self = .dismissed
            default: return nil
            }
        }
    }

    public let number: Int
    public let name: String
    public let phase: Phase

    /// 段階のフォルダ名として読めなければ `nil`。
    ///
    /// `30_発注済` のほか、`30 発注済`・`30発注済`・全角の `３０＿発注済` も読む。
    /// `10月分` や `12-22` のような日付・数量は段階とみなさない。
    public init?(folderName: String) {
        let normalized = folderName.precomposedStringWithCompatibilityMapping
            .trimmingCharacters(in: .whitespaces)
        let digits = normalized.prefix(while: \.isDigit)
        guard digits.count == 2, let number = Int(digits), let phase = Phase(number: number)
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
        self.phase = phase
    }

    /// 番号の直後にあれば、段階ではなく日付や数量とみなす文字
    private static let counters: Set<Character> = ["年", "月", "日", "円", "万", "個", "枚", "回", "本", "件", "%"]
}
