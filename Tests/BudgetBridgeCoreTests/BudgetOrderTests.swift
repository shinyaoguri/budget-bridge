import Testing

@testable import BudgetBridgeCore

@Suite struct BudgetOrderTests {
    private static let (old, new) = (FolderPath(["2025年度"]), FolderPath(["2026年度"]))
    private static let names = ["学内1_10万円", "学内2_10万円", "学内10_10万円"]

    private static func ledger(_ names: [String] = names) -> Ledger {
        let budgets = names.map { FolderNode.folder($0, [.folder("20_発注済"), .folder("80_完了")]) }
        return Ledger.read(
            root: .folder("研究費", [.folder("2025年度", budgets), .folder("2026年度", budgets)]))
    }

    private static func arranged(_ ledger: Ledger = ledger(), by order: BudgetOrder) -> [FolderPath] {
        var ledger = ledger
        ledger.arrange(by: order)
        return ledger.budgets.map(\.path)
    }

    private static func paths(_ period: FolderPath, _ names: String...) -> [FolderPath] {
        names.map { period.appending($0) }
    }

    @Test("並べ替えたまとまりの中だけが変わり、まとまりの順番は変わらない")
    func arranges() {
        var order = BudgetOrder()
        #expect(Self.arranged(by: order) == Self.ledger().budgets.map(\.path))
        order.arrange(Self.paths(Self.new, "学内10_10万円", "学内1_10万円", "学内2_10万円"), in: Self.new)
        #expect(
            Self.arranged(by: order)
                == Self.paths(Self.old, "学内1_10万円", "学内2_10万円", "学内10_10万円")
                + Self.paths(Self.new, "学内10_10万円", "学内1_10万円", "学内2_10万円"))
        #expect(order.isArranged(in: Self.new))
        #expect(!order.isArranged(in: Self.old))
    }

    @Test("ルートの直下の予算がまとまりの間にあっても、まとまりの順番は変わらない")
    func withoutPeriod() {
        let stages: [FolderNode] = [.folder("20_発注済"), .folder("80_完了")]
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder("A_10万円", stages), .folder("B年度", [.folder("科研費_10万円", stages)]),
                    .folder("C_10万円", stages),
                ]))
        var order = BudgetOrder()
        order.arrange(Self.paths(FolderPath(), "C_10万円", "A_10万円"), in: FolderPath())
        #expect(
            Self.arranged(ledger, by: order)
                == [
                    FolderPath(["C_10万円"]), FolderPath(["B年度", "科研費_10万円"]),
                    FolderPath(["A_10万円"]),
                ])
    }

    @Test("後から増えた予算は、名前の順で最後に置く。無くなった予算が残っていても崩れない")
    func unknownBudgets() {
        // 2 つ書かれていれば、先のほうを使う
        let order = BudgetOrder(Self.paths(Self.new, "学内10_10万円", "無い_10万円", "学内10_10万円"))
        #expect(
            Self.arranged(by: order).suffix(3)
                == Self.paths(Self.new, "学内10_10万円", "学内1_10万円", "学内2_10万円"))
    }

    @Test("名前の順に戻す。すでに並べ替えた一覧からでも戻る")
    func resets() {
        var order = BudgetOrder(
            Self.paths(Self.old, "学内2_10万円") + Self.paths(Self.new, "学内10_10万円"))
        var ledger = Self.ledger()
        ledger.arrange(by: order)
        order.arrange([], in: Self.new)
        #expect(order == BudgetOrder(Self.paths(Self.old, "学内2_10万円")))
        ledger.arrange(by: order)
        #expect(
            ledger.budgets.map(\.path)
                == Self.paths(Self.old, "学内2_10万円", "学内1_10万円", "学内10_10万円")
                + Self.paths(Self.new, "学内1_10万円", "学内2_10万円", "学内10_10万円"))
    }

    @Test("予算とまとまりの改名を追う")
    func relocates() {
        var order = BudgetOrder(Self.paths(Self.new, "学内2_10万円", "学内1_10万円"))
        let renamed = FolderPath(["R8"])
        order.relocate(by: [
            FolderRename(from: Self.new.appending("学内2_10万円"), to: Self.new.appending("基盤_20万円")),
            FolderRename(from: Self.new, to: renamed),
        ])
        #expect(order.paths == Self.paths(renamed, "基盤_20万円", "学内1_10万円"))
    }
}
