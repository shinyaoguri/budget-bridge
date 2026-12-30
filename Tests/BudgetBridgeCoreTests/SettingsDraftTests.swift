import Testing

@testable import BudgetBridgeCore

@Suite struct SettingsDraftTests {
    private static let (a, b) = (FolderPath(["A_10万円"]), FolderPath(["B_10万円"]))

    private static func ledger(
        _ names: [String] = ["A_10万円", "B_10万円"], stages: [String] = ["20_発注済", "80_完了"],
        root: BudgetMemo? = nil
    ) -> Ledger {
        var ledger = Ledger.read(
            root: .folder("研究費", names.map { .folder($0, stages.map { .folder($0) }) }))
        ledger.rootMemo = root
        return ledger
    }

    private static func stages(_ target: SettingsTarget, in ledger: Ledger) -> SettingsDraft<StageEdit> {
        var draft = SettingsDraft<StageEdit>()
        draft.follow(ledger)
        draft.choose(target, in: ledger)
        return draft
    }

    private static func rename(_ draft: inout SettingsDraft<StageEdit>, to name: String) {
        guard case .budget(var edit) = draft.edit else { return }
        edit.flows[0].stages[0].name = name
        draft.edit = .budget(edit)
    }

    private static func names(_ draft: SettingsDraft<StageEdit>) -> [String] {
        draft.edit?.rows.flatMap { $0.map(\.name) } ?? []
    }

    @Test("変えていなければ、ほかで変わった段階に従い、変えていれば、入力を残して保存のときに断る")
    func follows() throws {
        var draft = Self.stages(.budget(Self.a), in: Self.ledger())
        let new = Self.ledger(stages: ["20_注文済", "80_完了"])
        draft.follow(new)
        #expect(Self.names(draft) == ["注文済", "完了"])

        Self.rename(&draft, to: "依頼済")
        #expect(draft.isChanged)
        let other = Self.ledger(stages: ["20_手配済", "80_完了"])
        draft.follow(other)
        #expect(Self.names(draft) == ["依頼済", "完了"])
        guard case .budget(let edit) = draft.edit else {
            Issue.record("予算の段階ではない")
            return
        }
        #expect(throws: BudgetProblem.changedElsewhere) { try edit.plan(in: other, rootName: "研究費") }
        draft.load(in: other)
        #expect(!draft.isChanged)
        #expect(Self.names(draft) == ["手配済", "完了"])
    }

    @Test("段階に関わらない変更では作り直さない。打っている欄から、入力の位置が外れる")
    func keepsRows() {
        var draft = Self.stages(.budget(Self.a), in: Self.ledger())
        let rows = draft.edit?.rows
        draft.follow(Self.ledger(["A_10万円"]))
        #expect(draft.edit?.rows == rows)
    }

    @Test("保存していない入力があれば、ほかを選んでも替えない")
    func keepsInput() {
        let ledger = Self.ledger()
        var draft = Self.stages(.budget(Self.a), in: ledger)
        Self.rename(&draft, to: "依頼済")
        draft.choose(.budget(Self.b), in: ledger)
        #expect(draft.target == .budget(Self.a))
        #expect(Self.names(draft) == ["依頼済", "完了"])
        draft.load(in: ledger)
        draft.choose(.budget(Self.b), in: ledger)
        #expect(draft.target == .budget(Self.b))
    }

    @Test("保存すると、読み直すまで保存した内容を見せ、読み直したら従う")
    func saves() {
        let ledger = Self.ledger()
        var draft = Self.stages(.budget(Self.a), in: ledger)
        Self.rename(&draft, to: "依頼済")
        draft.finishSaving(hasWritten: true, in: ledger)
        #expect(draft.isSaved && !draft.isChanged)
        #expect(Self.names(draft) == ["依頼済", "完了"])
        let new = Self.ledger(stages: ["20_依頼済", "80_完了"])
        draft.follow(new)
        #expect(!draft.isSaved && !draft.isChanged)

        // 先に読み直していたら、待ち続けない
        Self.rename(&draft, to: "注文済")
        let newer = Self.ledger(stages: ["20_注文済", "80_完了"])
        draft.follow(newer)
        draft.finishSaving(hasWritten: true, in: newer)
        #expect(!draft.isSaved && !draft.isChanged)
        #expect(Self.names(draft) == ["注文済", "完了"])

        // 何も書いていなければ、読み直しは来ない
        Self.rename(&draft, to: "依頼済")
        draft.finishSaving(hasWritten: false, in: newer)
        #expect(!draft.isSaved && !draft.isChanged)
    }

    @Test("選んでいる予算の改名を追い、無くなれば、どの予算でも使うものに戻す")
    func followsBudget() {
        var draft = Self.stages(.budget(Self.a), in: Self.ledger())
        let renamed = FolderPath(["C_10万円"])
        draft.follow(
            Self.ledger(["B_10万円", "C_10万円"]), renames: [FolderRename(from: Self.a, to: renamed)])
        #expect(draft.target == .budget(renamed))
        #expect(!Self.names(draft).isEmpty)
        draft.follow(Self.ledger(["B_10万円"]))
        #expect(draft.target == .common)
        #expect(Self.names(draft) == ["未整理", "検討中", "発注済", "完了"])
    }

    @Test("メモを読めるようになったら、開き直さなくても始められる")
    func readsLater() {
        var draft = SettingsDraft<KindEdit>()
        draft.follow(Self.ledger(root: .unread))
        #expect(draft.edit == nil)
        draft.follow(Self.ledger(root: .text("支出の種別: 図書、旅費\n")))
        #expect(draft.edit?.kinds == ["図書", "旅費"])
        draft.edit?.selected = "旅費"
        draft.follow(Self.ledger(root: .text("支出の種別: 図書、旅費、設備\n")))
        #expect(draft.edit?.selected == "旅費")
        // 決まっていない途中の入力も、失わない
        draft.edit?.newName = "会"
        draft.follow(Self.ledger(root: .text("支出の種別: 図書\n")))
        #expect(draft.edit?.newName == "会")
    }
}
