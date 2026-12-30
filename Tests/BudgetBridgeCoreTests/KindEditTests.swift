import Testing

@testable import BudgetBridgeCore

@Suite struct KindEditTests {
    private static let blue = BudgetColor(red: 44, green: 142, blue: 254)
    private static let (a, b) = (FolderPath(["A_10万円"]), FolderPath(["B_10万円"]))

    private static func ledger(root: BudgetMemo? = nil, a: BudgetMemo? = nil, b: BudgetMemo? = nil) -> Ledger
    {
        let budget = { (name: String, cases: [String]) in
            FolderNode.folder(
                name, [.folder("20_発注済", cases.map { .folder($0) }), .folder("80_完了")])
        }
        var ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    budget("A_10万円", ["電球_1円_#消耗品", "机_2円_#設備", "切符_3円_#旅費 #設備"]),
                    budget("B_10万円", ["棚_4円_#設備", "椅子_5円"]),
                ]))
        ledger.rootMemo = root
        ledger.budgetMemos[Self.a] = a
        ledger.budgetMemos[Self.b] = b
        return ledger
    }

    private static func edit(_ ledger: Ledger, _ target: SettingsTarget = .common) throws -> KindEdit {
        try #require(KindEdit(target, in: ledger))
    }

    @Test("足して色を付けたものを、一覧と色として一緒に書く")
    func addsWithColor() throws {
        var edit = try Self.edit(Self.ledger())
        #expect(!edit.isSeparate)
        edit.newName = " 会議費 "
        #expect(edit.canAdd)
        #expect(throws: KindEdit.Problem.notAdded("会議費")) { try edit.check() }
        edit.add()
        #expect(edit.selected == "会議費")
        #expect(edit.newName.isEmpty)
        edit.input.choose(Self.blue)
        let new = try edit.newMemos(root: nil, budget: "色: #000000\n")
        #expect(new.root == "支出の種別: 消耗品、設備、旅費、謝金、その他、会議費\n会議費の色: #2C8EFE\n")
        #expect(new.budget == nil)
        #expect(edit.losses.isEmpty)
    }

    @Test("書いて読み直せない名前と、すでにある名前は足さない")
    func refusesNames() throws {
        var edit = try Self.edit(Self.ledger())
        for name in ["a b", "図書、本", "a_b", "図書:本"] {
            edit.newName = name
            edit.add()
            #expect(!edit.canAdd, "\(name)")
            #expect(throws: KindEdit.Problem.unusableName, "\(name)") { try edit.check() }
        }
        edit.newName = "旅費"
        #expect(throws: KindEdit.Problem.duplicated("旅費")) { try edit.check() }
        #expect(edit.kinds == ExpenseKinds.standard.names)
        edit.newName = "　"
        #expect(throws: Never.self) { try edit.check() }
    }

    @Test("何も変えなければ、何も書かない")
    func unchanged() throws {
        let ledger = Self.ledger(root: .text("支出の種別: 旅費 図書"), a: .text("支出の種別: 本"))
        for target in [SettingsTarget.common, .budget(Self.a)] {
            var edit = try Self.edit(ledger, target)
            // 並べ替えて、戻した
            edit.kinds = edit.kinds.reversed()
            edit.kinds = edit.kinds.reversed()
            #expect(!edit.isChanged)
            let new = try edit.newMemos(root: "支出の種別: 旅費 図書", budget: "支出の種別: 本")
            #expect(new.root == nil)
            #expect(new.budget == nil)
        }
    }

    @Test("消すと、ほかの種別の無い案件だけを、種別なしになるものとして数える。別の一覧の予算は数えない")
    func losses() throws {
        var edit = try Self.edit(Self.ledger())
        edit.selected = "設備"
        edit.remove("設備")
        #expect(edit.selected == "旅費")
        // 旅費も付いた切符は、旅費になる
        #expect(edit.losses == [.init(kind: "設備", count: 2)])
        edit.newName = "設備"
        edit.add()
        #expect(edit.losses.isEmpty)

        var other = try Self.edit(Self.ledger(b: .text("支出の種別: 設備")))
        other.remove("設備")
        #expect(other.losses == [.init(kind: "設備", count: 1)])
    }

    @Test("最後の 1 つは消せず、空の一覧にもできない")
    func keepsLast() throws {
        var edit = try Self.edit(Self.ledger(root: .text("支出の種別: 図書")))
        #expect(!edit.canRemove)
        edit.remove("図書")
        edit.kinds = []
        #expect(edit.kinds == ["図書"])
    }

    @Test("予算を選んでも、別の一覧にするまでは、どの予算でも使う一覧を変えられない")
    func readOnly() throws {
        var edit = try Self.edit(Self.ledger(), .budget(Self.a))
        #expect(!edit.isEditable)
        edit.remove("設備")
        edit.newName = "図書"
        edit.add()
        edit.kinds = ["本"]
        #expect(edit.kinds == ExpenseKinds.standard.names)
    }

    @Test("この予算だけの一覧にすると、共通の一覧から始めて予算のメモに書き、ほかの予算の一覧は変えない")
    func separates() throws {
        var edit = try Self.edit(Self.ledger(), .budget(Self.a))
        edit.setSeparate(true)
        #expect(edit.kinds == ExpenseKinds.standard.names)
        #expect(edit.isChanged)
        edit.remove("設備")
        // B の棚は変わらない
        #expect(edit.losses == [.init(kind: "設備", count: 1)])
        let new = try edit.newMemos(root: nil, budget: "終了: 2027-01-31\r\n\r\n文\r\n")
        #expect(new.root == nil)
        #expect(new.budget == "終了: 2027-01-31\r\n支出の種別: 消耗品、旅費、謝金、その他\r\n\r\n文\r\n")
        // やめると、どちらにも書かない
        edit.setSeparate(false)
        #expect(edit.kinds == ExpenseKinds.standard.names)
        #expect(!edit.isChanged)
        let none = try edit.newMemos(root: nil, budget: nil)
        #expect(none.root == nil && none.budget == nil)
    }

    @Test("この予算だけの一覧をやめると、予算の一覧だけを消し、共通の一覧に戻す")
    func joins() throws {
        let memo = "支出の種別: 図書\n終了: 2027-01-31\n"
        var edit = try Self.edit(Self.ledger(root: .text("支出の種別: 旅費、設備\n"), a: .text(memo)), .budget(Self.a))
        #expect(edit.isSeparate)
        #expect(edit.kinds == ["図書"])
        edit.setSeparate(false)
        #expect(edit.kinds == ["旅費", "設備"])
        #expect(edit.selected == "旅費")
        let new = try edit.newMemos(root: "支出の種別: 旅費、設備\n", budget: memo)
        #expect(new.root == nil)
        #expect(new.budget == "終了: 2027-01-31\n")
    }

    @Test("開いた後にほかの Mac で変えられた、触っていない種別の色を戻さない")
    func keepsOtherColors() throws {
        var edit = try Self.edit(Self.ledger(root: .text("設備の色: #000000\n")))
        edit.selected = "旅費"
        edit.input.choose(Self.blue)
        #expect(
            try edit.newMemos(root: "設備の色: #9A71F5\n", budget: nil).root
                == "設備の色: #9A71F5\n旅費の色: #2C8EFE\n")
    }

    @Test("変えた一覧が、開いた後にほかで変えられていれば分かる。色だけなら、共通の一覧は問わない")
    func outdated() throws {
        var edit = try Self.edit(Self.ledger())
        let changed = Self.ledger(root: .text("支出の種別: 図書"))
        #expect(!edit.isOutdated(in: changed))
        edit.remove("設備")
        #expect(!edit.isOutdated(in: Self.ledger(root: .text("旅費の色: #000000"))))
        #expect(edit.isOutdated(in: changed))
        // 予算の一覧は、共通の一覧に書くことと関わらない
        let own = Self.ledger(a: .text("支出の種別: 図書"))
        #expect(!edit.isOutdated(in: own))
        #expect(try Self.edit(Self.ledger(), .budget(Self.a)).isOutdated(in: own))
    }

    @Test("色が決まっていなければ、選んでいない種別でも理由を出す。消した種別は問わない")
    func refusesColor() throws {
        var edit = try Self.edit(Self.ledger(root: .text("旅費の色: #2C8EFE\n")))
        edit.selected = "旅費"
        edit.input[.green] = "256"
        edit.selected = "設備"
        #expect(throws: KindEdit.Problem.color(kind: "旅費", .outOfRange(.green))) { try edit.check() }
        #expect(edit.color(of: "旅費") == Self.blue)
        edit.remove("旅費")
        #expect(throws: Never.self) { try edit.check() }
    }

    @Test("メモを読めていなければ開かない。ルート自身が予算なら、共通の一覧だけを変えられる")
    func opens() throws {
        #expect(KindEdit(.common, in: Self.ledger(root: .unread)) == nil)
        #expect(KindEdit(.budget(Self.a), in: Self.ledger(a: .unsupported)) == nil)
        #expect(KindEdit(.common, in: Self.ledger(a: .unsupported)) != nil)
        #expect(KindEdit(.budget(FolderPath(["無い"])), in: Self.ledger()) == nil)
        var ledger = Ledger.read(root: .folder("科研費_10万円", [.folder("20_発注済"), .folder("80_完了")]))
        let memo = "支出の種別: 図書\n"
        ledger.rootMemo = .text(memo)
        ledger.budgetMemos[FolderPath()] = .text(memo)
        #expect(KindEdit(.budget(FolderPath()), in: ledger) == nil)
        var edit = try Self.edit(ledger)
        edit.setSeparate(true)
        #expect(!edit.isSeparate)
        edit.newName = "本"
        edit.add()
        let new = try edit.newMemos(root: memo, budget: nil)
        #expect(new.root == "支出の種別: 図書、本\n")
        #expect(new.budget == nil)
    }
}
