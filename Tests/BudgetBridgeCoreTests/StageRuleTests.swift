import Testing

@testable import BudgetBridgeCore

/// 残額に入れない段階を、名前の全体を囲むかっこで表す
@Suite struct StageRuleTests {
    @Test(
        "名前の全体を囲むかっこだけを、残額に入れない印として読む",
        arguments: [
            ("10_(検討中)", "検討中", false), ("１０＿（検討中）", "検討中", false), ("80b_(見送り)", "見送り", false),
            ("10_( 検討中 )", "検討中", false), ("10_((検討中))", "検討中", false), ("10(検討中)", "検討中", false),
            ("10_(発注済(カード))", "発注済(カード)", false),
            ("20_発注済(カード)", "発注済(カード)", true), ("20_(仮)発注済", "(仮)発注済", true),
            ("20_(甲)(乙)", "(甲)(乙)", true), ("20_()", "()", true), ("20_[検討中]", "[検討中]", true),
        ])
    func mark(folderName: String, name: String, deducts: Bool) throws {
        let stage = try #require(Stage(folderName: folderName))
        #expect(stage.name == name)
        #expect(stage.deducts == deducts)
        #expect(!stage.hasUnclosedMark)
    }

    @Test("かっこの片方が欠けていれば、引いたうえで見分けられる", arguments: ["(検討中", "検討中)", "（検討中", "((検討中)"])
    func unclosed(name: String) throws {
        let stage = try #require(Stage(folderName: "10_" + name))
        #expect(stage.deducts)
        #expect(stage.hasUnclosedMark)
    }

    /// 段階ごとに、桁の違う金額を 1 件ずつ置く
    private func ledger(_ stages: [String], flow: [String] = []) -> Ledger {
        var yen = 1
        func folders(_ names: [String]) -> [FolderNode] {
            names.map { name in
                defer { yen *= 10 }
                return .folder(name, [.folder("品物_\(yen)円")])
            }
        }
        let own = folders(stages)
        let trip = flow.isEmpty ? [] : [FolderNode.folder("出張", folders(flow))]
        return Ledger.read(root: .folder("研究費", [.folder("科研費A_10万円", own + trip)]))
    }

    private func balance(_ ledger: Ledger) throws -> Balance {
        try #require(ledger.balance(of: ledger.budgets[0]))
    }

    @Test(
        "かっこで囲んだ段階だけを、残額に入れない。番号は関わらない",
        arguments: [
            (["10_検討中", "20_発注済", "80_完了"], 0), (["10_(検討中)", "20_発注済", "80_完了"], 1),
            (["90_(検討中)", "85_発注済", "11_(完了)"], 101),
        ])
    func deducted(stages: [String], notDeducted: Int) throws {
        let ledger = ledger(stages)
        let balance = try balance(ledger)
        #expect([balance.deducted, balance.notDeducted] == [111 - notDeducted, notDeducted])
        #expect(balance.remaining == 100_000 - 111 + notDeducted)
        #expect(!balance.isIncomplete)
        #expect(ledger.reviews.isEmpty)
    }

    @Test("かっこの片方が欠けた段階は知らせ、残額を不完全にする")
    func unclosedBalance() throws {
        let ledger = ledger(["10_(検討中", "20_発注済"])
        let path = FolderPath(["科研費A_10万円", "10_(検討中"])
        #expect(ledger.reviews == [Review(path: path, reason: .unclosedStageMark)])
        #expect(try balance(ledger).remaining == 100_000 - 11)
        #expect(try balance(ledger).uncounted == [path])
        #expect(ledger.budgets[0].stageRules.map(\.isUnclear) == [true, false])
    }

    @Test("金額の決まらない案件は、引く段階にあるときだけ残額を不完全にする", arguments: [("10_(検討中)", 0), ("10_検討中", 1)])
    func missingYen(stage: String, uncounted: Int) throws {
        let root = FolderNode.folder("科研費A_10万円", [.folder(stage, [.folder("電球")]), .folder("80_完了")])
        #expect(try balance(Ledger.read(root: root)).uncounted.count == uncounted)
    }

    private func names(_ renames: [FolderRename]) -> [String] {
        renames.map { "\($0.from.name ?? "") → \($0.to.name ?? "")" }
    }

    @Test("流れが違う同じ名前の段階は、1 つにまとめて一緒に変える")
    func together() {
        let rules = ledger(["10_検討中", "３０＿発注済"], flow: ["25b_発注済", "80_精算済"]).budgets[0].stageRules
        #expect(rules.map(\.label) == ["検討中", "発注済", "精算済"])
        #expect(
            names(rules[1].renames(deducting: false)) == ["３０＿発注済 → 30_(発注済)", "25b_発注済 → 25b_(発注済)"])
        #expect(rules[1].renames(deducting: true).isEmpty)
    }

    @Test("引くかどうかがそろっていなければ、フォルダごとに分けて選べる")
    func mixed() {
        let rules = ledger(["10_検討中", "30_発注済"], flow: ["25_(発注済)", "80_精算済"]).budgets[0].stageRules
        #expect(rules.map(\.label) == ["検討中", "30_発注済", "出張/25_(発注済)", "精算済"])
        #expect(rules.map(\.deducts) == [true, true, false, true])
        #expect(names(rules[2].renames(deducting: true)) == ["25_(発注済) → 25_発注済"])
    }
}
