import Testing

@testable import BudgetBridgeCore

@Suite struct CaseDraftTests {
    /// 保存できない理由
    private func problem(_ draft: CaseDraft) -> CaseDraftProblem? {
        do {
            _ = try draft.folderName()
            return nil
        } catch { return error }
    }

    private func draft(_ folderName: String = "Acme 電球", _ edit: (inout CaseDraft) -> Void) -> CaseDraft {
        var draft = CaseDraft(folderName: folderName)
        edit(&draft)
        return draft
    }

    @Test("今の内容を欄に分け、変えなければ同じ名前になる")
    func fields() throws {
        let name = "2026-12-22_Acme 解析ソフト_$120_約15000円+500円_#展示 #授業"
        let draft = CaseDraft(folderName: name)
        #expect(draft.date == "2026-12-22")
        #expect(draft.title == "Acme 解析ソフト")
        #expect(draft.foreignAmount == "$120")
        #expect(draft.amount == "約15000円+500円")
        #expect(draft.labels == "展示 授業")
        #expect(try draft.folderName() == name)
    }

    @Test(
        "金額は、名前に書くときと同じ形で打てる",
        arguments: [
            ("15000円+500円", "15000円+500円"), ("¥12,800", "12800円"), ("12800", "12800円"), ("1.5万", "15000円"),
            ("約800円", "約800円"), (" ", ""),
        ])
    func amount(text: String, expected: String) throws {
        let name = try draft { $0.amount = text }.folderName()
        #expect(name == (expected.isEmpty ? "Acme 電球" : "Acme 電球_\(expected)"))
    }

    @Test("名前にある「約」は金額の欄に残り、金額を直すか「約」を消すと外れる")
    func approximate() throws {
        #expect(CaseDraft(folderName: "電球_約500円").isApproximate)
        #expect(try draft("電球_約500円") { $0.labels = "展示" }.folderName() == "電球_約500円_#展示")
        for amount in ["500円", "620"] {
            let draft = draft("電球_約500円") { $0.amount = amount }
            #expect(!draft.isApproximate)
            #expect(try draft.folderName() == (amount == "620" ? "電球_620円" : "電球_500円"))
        }
    }

    @Test("日付は区切りが違っても読み、ラベルの # は省ける", arguments: ["2026-12-22", "20261222", "2026/12/22", "２０２６.１２.２２"])
    func dateAndLabels(date: String) throws {
        let draft = draft {
            $0.date = date
            $0.labels = "展示  #授業 ＃会場"
        }
        #expect(try draft.folderName() == "2026-12-22_Acme 電球_#展示 #授業 #会場")
    }

    @Test("既存のラベルを選ぶと付き、もう一度選ぶと外れる")
    func toggleLabel() {
        var draft = CaseDraft(folderName: "電球_#展示")
        draft.toggleLabel("授業")
        #expect(draft.labels == "展示 授業")
        draft.toggleLabel("展示")
        #expect(draft.labels == "授業")
    }

    @Test("読めない入力は、欄ごとの理由を付けて断る")
    func unreadable() {
        #expect(problem(draft { $0.date = "12月22日" }) == .unreadableDate)
        #expect(problem(draft { $0.date = "2026-02-30" }) == .impossibleDate)
        #expect(problem(draft { $0.amount = "12,80円" }) == .unreadableAmount)
        #expect(problem(draft { $0.amount = "$120" }) == .unreadableAmount)
        #expect(problem(draft { $0.foreignAmount = "120" }) == .unreadableForeignAmount)
    }

    @Test("別の意味に読まれる件名と、フォルダ名にできない件名を断る")
    func unusableTitle() {
        #expect(problem(draft { $0.title = " " }) == .name(.missingTitle))
        #expect(problem(draft { $0.title = ".電球" }) == .name(.hiddenTitle))
        #expect(
            problem(
                draft {
                    $0.date = "2026-12-22"
                    $0.title = ".電球"
                }) == .name(.hiddenTitle))
        #expect(problem(draft { $0.title = "A4:B5 用紙" }) == .name(.unusableCharacter))
        #expect(problem(draft { $0.title = "電球\n工具" }) == .name(.unusableCharacter))
        #expect(
            problem(draft { $0.title = "電球 500円" }) == .name(.misread(CaseName.read("電球 500円"))))
        #expect(problem(draft { $0.labels = "展示_会場" }) != nil)
    }

    @Test("金額が 2 つあれば、どれかに決めるまで名前にしない")
    func twoAmounts() throws {
        var draft = CaseDraft(folderName: "電球_500円_約800円")
        #expect(draft.amountChoices.map(\.text) == ["500円", "約800円"])
        #expect(problem(draft) == .undecidedAmount)
        draft.choose(draft.amountChoices[1])
        #expect(try draft.folderName() == "電球_約800円")
        draft.amount = "1300円"
        #expect(try draft.folderName() == "電球_1300円")
    }

    @Test("外貨が 2 つあれば、どれかに決めるまで名前にしない")
    func twoForeignAmounts() throws {
        var draft = CaseDraft(folderName: "電球_$5_$8_900円")
        #expect(problem(draft) == .undecidedForeignAmount)
        draft.choose(draft.foreignChoices[0])
        #expect(try draft.folderName() == "電球_$5_900円")
    }

    @Test("「円」の無い金額は、金額に決めるか件名を書き換えるまで名前にしない")
    func unclearAmount() throws {
        let draft = CaseDraft(folderName: "電球_12800")
        #expect(problem(draft) == .name(.misread(CaseName.read("電球_12800"))))

        var amount = draft
        amount.choose(draft.amountChoices[0])
        #expect(try amount.folderName() == "電球_12800円")

        var title = draft
        title.title = "電球 12800"
        #expect(try title.folderName() == "電球 12800")
    }

    @Test("暦に無い日付は、日付の欄に移して直させる", arguments: ["2026-02-30_電球_500円", "2026-02-30 電球_500円"])
    func impossibleDate(folderName: String) throws {
        var draft = CaseDraft(folderName: folderName)
        #expect(draft.date == "2026-02-30")
        #expect(draft.title == "電球")
        #expect(problem(draft) == .impossibleDate)
        draft.date = "2026-02-28"
        #expect(try draft.folderName() == "2026-02-28_電球_500円")
    }

    @Test("複製の印は、複製ではないと確かめるまで外さない")
    func copy() throws {
        var draft = CaseDraft(folderName: "電球_500円 (1)")
        draft.labels = "展示"
        #expect(problem(draft) == .undecidedCopy)
        draft.isConfirmedNotCopy = true
        #expect(try draft.folderName() == "電球_500円_#展示")
    }

    @Test("「整える」のは、問題なく読めて標準の形と違う名前だけ")
    func tidied() {
        #expect(CaseName.tidied("20261222 電球 ¥12,800 #展示") == "2026-12-22_電球_12800円_#展示")
        for name in ["2026-12-22_電球_12800円", "電球", "電球_500円_800円", "電球_12800", "電球_500円のコピー", ".電球 500円"] {
            #expect(CaseName.tidied(name) == nil, "\(name)")
        }
    }
}

@Suite struct CaseEditTests {
    private func card(_ name: String, stage: String = "20_発注済") throws -> LocatedCase {
        let root = FolderNode.folder("科研費A_10万円", [.folder(stage, [.folder(name)]), .folder("89_完了")])
        return try #require(Ledger.read(root: root).cards.first)
    }

    @Test("書き方が違うだけの入力は、変更とみなさない")
    func dirty() throws {
        var edit = CaseEdit(card: try card("電球_500円"))
        #expect(!edit.isDirty)
        edit.draft.amount = "¥500"
        #expect(!edit.isDirty)
        #expect(edit.nameToSave == nil)
        edit.draft.amount = "読めない"
        #expect(edit.isDirty)
        #expect(edit.nameToSave == nil)
        edit.draft.amount = "600円"
        #expect(edit.nameToSave == "電球_600円")
        edit.startSaving()
        #expect(edit.nameToSave == nil)
    }

    @Test("保存した名前で見つかれば、編集は終わる")
    func saved() throws {
        var edit = CaseEdit(card: try card("電球_500円"))
        edit.draft.amount = "600"
        edit.startSaving()
        edit.follow(try card("電球_600円"))
        #expect(!edit.isDirty)
        #expect(!edit.isSaving)
        #expect(!edit.isRenamedElsewhere)
        #expect(edit.draft.amount == "600円")
    }

    @Test("編集中にほかで改名されたら、入力を残し、選ぶまで保存させない")
    func renamedElsewhere() throws {
        var edit = CaseEdit(card: try card("電球_500円"))
        edit.draft.amount = "600円"
        edit.follow(try card("電球 白_500円"))
        #expect(edit.isRenamedElsewhere)
        #expect(edit.draft.amount == "600円")
        #expect(edit.nameToSave == nil)

        // 選ぶ前に読み直しても、知らせは消えない
        edit.follow(try card("電球 白_500円"))
        #expect(edit.isRenamedElsewhere)

        var kept = edit
        kept.keepDraft()
        #expect(kept.nameToSave == "電球_600円")
        edit.discardDraft()
        #expect(edit.draft.title == "電球 白")
        #expect(!edit.isDirty)
    }

    @Test("何も打っていなければ、ほかで変わった名前にそのまま合わせる")
    func followsQuietly() throws {
        var edit = CaseEdit(card: try card("電球_500円"))
        edit.follow(try card("電球 白_700円"))
        #expect(!edit.isRenamedElsewhere)
        #expect(edit.draft.title == "電球 白")
    }

    @Test("名前が同じまま段階だけ移っても、入力は続けられる")
    func movedElsewhere() throws {
        var edit = CaseEdit(card: try card("電球_500円"))
        edit.draft.title = "電球 白"
        edit.follow(try card("電球_500円", stage: "30_受取済"))
        #expect(edit.card.item.stage.name == "受取済")
        #expect(edit.nameToSave == "電球 白_500円")
    }

    @Test("見つからない間は保存させず、また見つかれば続けられる")
    func missing() throws {
        var edit = CaseEdit(card: try card("電球_500円"))
        edit.draft.title = "電球 白"
        edit.follow(nil)
        #expect(edit.isMissing)
        #expect(edit.isDirty)
        #expect(edit.nameToSave == nil)
        edit.follow(try card("電球_500円"))
        #expect(edit.nameToSave == "電球 白_500円")
    }

    @Test("種別を選ぶと、今の名前から種別だけを変えて保存し、ほかの入力を残す")
    func choosesKind() throws {
        var edit = CaseEdit(card: try card("電球_500円_#急ぎ"))
        edit.draft.amount = "600円"
        edit.draft.labels = "急ぎ 展示"
        #expect(edit.chooseKind("旅費", in: .standard) == "電球_500円_#旅費 #急ぎ")
        #expect(edit.isSaving)
        #expect(edit.losesInputOnClose)
        // 保存が終わるまでは、次を選べない
        #expect(edit.chooseKind("設備", in: .standard) == nil)
        // 改名の前に読んだ結果が、先に届くことがある
        edit.follow(try card("電球_500円_#急ぎ"))
        edit.follow(try card("電球_500円_#旅費 #急ぎ"))
        #expect(!edit.isRenamedElsewhere)
        #expect(edit.nameToSave == "電球_600円_#旅費 #急ぎ #展示")
        // 取り消したとき
        edit.follow(try card("電球_500円_#急ぎ"))
        #expect(!edit.isRenamedElsewhere)
        #expect(edit.nameToSave == "電球_600円_#急ぎ #展示")
    }

    @Test("ラベルのほかも変わっていれば、今までどおり行き違いとして知らせる")
    func relabeledAndRenamedElsewhere() throws {
        var edit = CaseEdit(card: try card("電球_500円"))
        edit.draft.amount = "600円"
        edit.follow(try card("電球 白_500円_#旅費"))
        #expect(edit.isRenamedElsewhere)
        // どうするかを決める前にラベルだけが変わっても、知らせは消えない
        edit.follow(try card("電球 白_500円_#設備"))
        #expect(edit.isRenamedElsewhere)
        #expect(edit.chooseKind("旅費", in: .standard) == nil)
    }

    @Test("種別だけを保存している間は、閉じても失う入力が無い")
    func savesOnlyKind() throws {
        var edit = CaseEdit(card: try card("電球_500円"))
        #expect(edit.chooseKind("旅費", in: .standard) == "電球_500円_#旅費")
        #expect(!edit.losesInputOnClose)
        edit.failSaving()
        #expect(edit.losesInputOnClose)
        // 保存できなかった種別を元に戻せば、することは無い
        #expect(edit.chooseKind(nil, in: .standard) == nil)
        #expect(!edit.isDirty)
    }

    private func day(_ day: Int) throws -> CalendarDate {
        try #require(CalendarDate(year: 2026, month: 12, day: day))
    }

    @Test("カレンダーで日付を選ぶと、今の名前から日付だけを変えて保存し、ほかの入力を残す。取り消しても残る")
    func choosesDay() throws {
        var edit = CaseEdit(card: try card("電球_500円_#急ぎ"))
        edit.draft.amount = "600円"
        #expect(edit.chooseDay(try day(22)) == "2026-12-22_電球_500円_#急ぎ")
        #expect(edit.isSaving)
        #expect(edit.losesInputOnClose)
        // 保存が終わるまでは、次を選べない
        #expect(edit.chooseDay(try day(23)) == nil)
        // 改名の前に読んだ結果が、先に届くことがある
        edit.follow(try card("電球_500円_#急ぎ"))
        edit.follow(try card("2026-12-22_電球_500円_#急ぎ"))
        #expect(!edit.isRenamedElsewhere)
        #expect(edit.nameToSave == "2026-12-22_電球_600円_#急ぎ")
        edit.follow(try card("電球_500円_#急ぎ"))
        #expect(!edit.isRenamedElsewhere)
        #expect(edit.nameToSave == "電球_600円_#急ぎ")
    }

    @Test("カレンダーで日付を消せる。暦に無い日付も、選べば直る")
    func clearsDay() throws {
        var edit = CaseEdit(card: try card("2026-12-22_電球_500円"))
        #expect(edit.chooseDay(nil) == "電球_500円")
        #expect(!edit.losesInputOnClose)
        var impossible = CaseEdit(card: try card("2026-02-30_電球_500円"))
        #expect(impossible.chooseDay(try day(22)) == "2026-12-22_電球_500円")
    }

    @Test("今と同じ日を選んだら、書き方が標準でなくても名前を変えない", arguments: ["2026-12-22_電球_500円", "20261222 電球 500円"])
    func choosesSameDay(folderName: String) throws {
        var edit = CaseEdit(card: try card(folderName))
        #expect(edit.chooseDay(try day(22)) == nil)
        #expect(!edit.isSaving)
        #expect(!edit.isDirty)
    }

    @Test("打ちかけの日付があるときに、ほかで別の日付に変われば、行き違いとして知らせる")
    func redatedElsewhere() throws {
        var edit = CaseEdit(card: try card("2026-12-01_電球_500円"))
        edit.draft.date = "2026-12-22"
        edit.follow(try card("2026-12-10_電球_500円"))
        #expect(edit.isRenamedElsewhere)
        #expect(edit.draft.date == "2026-12-22")
        #expect(edit.chooseDay(try day(23)) == nil)
    }

    @Test(
        "欄に打った日付を読む。空か、読めなければ無い",
        arguments: [("2026/12/22", 22), ("20261222", 22), ("", nil), ("2026-12-32", nil), ("12-22", nil)])
    func readsDay(text: String, expected: Int?) throws {
        var draft = CaseDraft()
        draft.date = text
        #expect(draft.day == (try expected.map { try day($0) }))
    }

    @Test("名前を決められない案件で種別を選んだら、入力に残して「保存」に任せる", arguments: ["電球_500円_600円"])
    func choosesKindWithoutName(folderName: String) throws {
        var edit = CaseEdit(card: try card(folderName))
        #expect(edit.chooseKind("旅費", in: .standard) == nil)
        #expect(!edit.isSaving)
        #expect(edit.draft.labelList == ["旅費"])
    }

    @Test("入力の途中では「整える」を出さない")
    func tidiedName() throws {
        var edit = CaseEdit(card: try card("電球 500円"))
        #expect(edit.tidiedName == "電球_500円")
        edit.draft.title = "電球 白"
        #expect(edit.tidiedName == nil)
    }

    @Test("ラベルの候補は、重ねずに並べる")
    func labels() {
        let root = FolderNode.folder(
            "科研費A_10万円",
            [.folder("10_検討中", [.folder("電球_#展示"), .folder("工具_#展示 #会場")]), .folder("80_完了")])
        #expect(Ledger.read(root: root).labels.sorted() == ["会場", "展示"].sorted())
    }
}
