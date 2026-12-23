import Foundation

/// 「まとまり」の欄の下に開く一覧。開いているかと、矢印キーで選びかけている行
public struct PeriodList: Hashable, Sendable {
    public enum Choice: Hashable, Sendable {
        case existing(String)
        /// 打った名前のまとまりがまだ無い
        case new(String)

        public var name: String {
            switch self {
            case .existing(let name), .new(let name): name
            }
        }
    }

    public private(set) var isOpen = false
    /// 選びかけている行。まだ欄には入っていない
    public private(set) var highlighted: Choice?

    public init() {}

    public mutating func open() { isOpen = true }

    public mutating func close() { self = PeriodList() }

    /// 欄の文字が打ち変わった。選びかけを残すと、次の Return が打った名前を捨ててしまう
    public mutating func typed() {
        highlighted = nil
        isOpen = true
    }

    /// 矢印キー。閉じていれば開くだけにする
    public mutating func move(by step: Int, in choices: [Choice]) {
        guard isOpen else { return open() }
        guard !choices.isEmpty else { return }
        guard let index = highlighted.flatMap(choices.firstIndex) else {
            highlighted = step > 0 ? choices.first : choices.last
            return
        }
        highlighted = choices[min(max(index + step, 0), choices.count - 1)]
    }

    /// Return を押した。選びかけていればそれを返して閉じる。`nil` なら、欄の文字のまま進めてよい
    public mutating func confirm() -> Choice? {
        guard isOpen, let highlighted else { return nil }
        close()
        return highlighted
    }
}

extension Ledger {
    /// 新しい予算を置ける、すでにあるまとまり。
    ///
    /// 予算はルートの直下のまとまりにだけ作るので、より深い場所にあるものは入れない。
    public var periods: [String] {
        Set(budgets.map(\.path.parent).filter { $0.components.count == 1 }.compactMap(\.name))
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// 一覧に並べるもの。打った名前のまとまりがまだ無ければ、新しく作るものとして最後に足す
    public func periodChoices(typed text: String) -> [PeriodList.Choice] {
        let periods = periods
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // 多くのディスクは、大文字と小文字だけが違う名前を同じとみなす
        let isNew = !name.isEmpty && !periods.contains { $0.lowercased() == name.lowercased() }
        return periods.map { .existing($0) } + (isNew ? [.new(name)] : [])
    }
}
