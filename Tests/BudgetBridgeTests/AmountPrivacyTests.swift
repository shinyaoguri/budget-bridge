import SwiftUI
import Testing

@testable import BudgetBridge
@testable import BudgetBridgeCore

/// 金額を隠すかどうかと、隠したときに画面へ出す文
@MainActor @Suite struct AmountPrivacyTests {
    private let defaults = TemporaryDefaults()

    @Test("初めは見せ、目のボタンで切り替える。切り替えは設定に残さない")
    func toggle() {
        let privacy = AmountPrivacy(defaults: defaults)
        #expect(privacy.amounts == .shown)
        #expect(privacy.toggleTitle == "金額を隠す")
        privacy.toggle()
        #expect(privacy.amounts == .hidden)
        #expect(privacy.toggleTitle == "金額を見せる")
        #expect(AmountPrivacy(defaults: defaults).amounts == .shown)
        privacy.toggle()
        #expect(privacy.amounts == .shown)
    }

    @Test("設定すると、起動したときから隠しておく")
    func atLaunch() {
        defaults.set(true, forKey: AppSetting.hidesAmountsAtLaunch)
        #expect(AmountPrivacy(defaults: defaults).amounts == .hidden)
    }

    @Test("ほかのアプリに移ったら隠すのは、設定したときだけ。動かしたまま設定を変えても効く")
    func leaving() {
        let privacy = AmountPrivacy(defaults: defaults)
        privacy.leaveApp()
        #expect(privacy.amounts == .shown)
        defaults.set(true, forKey: AppSetting.hidesAmountsOnLeaving)
        privacy.leaveApp()
        #expect(privacy.amounts == .hidden)
        // 隠してあるときに、見せる方へ切り替えない
        privacy.leaveApp()
        #expect(privacy.amounts == .hidden)
    }

    @Test("渡し忘れた画面では隠す")
    func environmentDefault() {
        #expect(EnvironmentValues().amounts == .hidden)
    }

    private static let ledger = Ledger.read(
        root: .folder(
            "研究費",
            [
                .folder(
                    "2026年度",
                    [
                        .folder(
                            "科研費A_7654321円",
                            [
                                .folder("10_(検討中)", [.folder("机_$765")]),
                                .folder(
                                    "20_発注済",
                                    [
                                        .folder("電球_約76543円_#設備"), .folder("椅子_7000円+654円_$765"),
                                        .folder("棚_76543"),
                                    ]),
                                .folder("80_完了"),
                            ])
                    ])
            ]))

    @Test("額・合計・説明のどれにも、金額の数字を残さない")
    func texts() throws {
        let ledger = Self.ledger
        let budget = try #require(ledger.budgets.first)
        let balance = try #require(ledger.balance(of: budget))
        let spending = KindSpending(of: budget.deductions, by: .standard)
        var texts = [balance.breakdown(.hidden), balance.usageText(.hidden)]
        texts += ledger.periodGroups.compactMap { $0.totalText(.hidden) }
        texts += spending.rows.map { spending.text(of: $0, .hidden) }
        texts += Board(budget: budget).columns.map { $0.subtotal.spoken(.hidden) }
        texts += CaseSearchIndex(ledger).results(for: try #require(CaseQuery("科研費"))).map {
            $0.amountText(.hidden)
        }
        texts += Notices(ledger: ledger, scope: FolderPath()).uncounted.flatMap {
            [$0.path.description, $0.message ?? ""].map { AmountDisplay.hidden.hiding(in: $0) }
        }
        let cards = ledger.cards
        for source in cards {
            for target in cards where source.id != target.id {
                let overlap = CaseOverlap(source: source, target: target)
                texts += [overlap.title(.hidden), overlap.message(.hidden)]
            }
        }
        #expect(texts.count > 15)
        #expect(texts.contains { $0.contains(AmountDisplay.mask) })
        for text in texts { #expect(!text.contains("76") && !text.contains("654"), "\(text)") }
    }

    @Test("入力の誤りの文では、名前の金額を隠し、書き方の例は隠さない")
    func problems() {
        #expect(BudgetProblem.unreadableAmount.message(.hidden).contains("120万円"))
        #expect(NewCaseProblem.draft(.unreadableForeignAmount).message(.hidden).contains("$120"))
        let taken = BudgetProblem.nameTaken(FolderPath(["2026年度", "科研費A_76543円"]))
        #expect(taken.message(.hidden) == "「2026年度 > 科研費A_****円」は、すでにあります")
        #expect(taken.message(.shown).contains("76543円"))
    }
}
