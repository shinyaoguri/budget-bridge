import Testing

@testable import BudgetBridgeCore

@Suite struct LedgerTests {
    /// 設計の例と同じ形の木
    private static let sample = FolderNode.folder(
        "研究費",
        [
            .file("はじめにお読みください.txt"),
            .folder(
                "2026年度",
                [
                    .folder(
                        "科研費A_120万円",
                        [
                            .folder("10_(検討中)", [.folder("Acme モニタ 27インチ_約40000円")]),
                            .folder(
                                "20_発注済",
                                [
                                    .folder("2026-12-22_Acme フィラメント 白 1kg_12800円"),
                                    .folder("2026-12-20_Acme 解析ソフト_$120_約18000円+500円"),
                                ]),
                            .folder("80_完了", [.folder("2026-11-01_Acme 電球_1200円")]),
                            .folder("90_(見送り)", [.folder("Acme 椅子_30000円")]),
                        ]),
                    .folder(
                        "予算未定", [.folder("10_検討中", [.folder("Acme 工具")]), .folder("80_完了")]),
                ]),
        ])

    private func budget(_ children: [FolderNode], name: String = "科研費A_10万円") -> FolderNode {
        .folder("研究費", [.folder("2026年度", [.folder(name, children)])])
    }

    private func path(_ components: String...) -> FolderPath { FolderPath(components) }

    @Test("設計の例から、予算ごとの残額が出る")
    func sampleBalance() throws {
        let ledger = Ledger.read(root: Self.sample)
        #expect(ledger.reviews.isEmpty)
        #expect(ledger.others.isEmpty)
        #expect(ledger.budgets.map(\.name) == ["科研費A", "予算未定"])
        #expect(ledger.budgets.map(\.period) == ["2026年度", "2026年度"])

        let balance = try #require(ledger.balance(of: ledger.budgets[0]))
        #expect(balance.budget == 1_200_000)
        #expect(balance.deducted == 32_500)
        #expect(balance.notDeducted == 70_000)
        #expect(balance.remaining == 1_167_500)
        #expect(!balance.isIncomplete)

        #expect(ledger.balance(of: ledger.budgets[1]) == nil)
    }

    @Test("まとまりを省略しても、流れを挟んでも、同じ予算に集まる")
    func layouts() throws {
        let root = FolderNode.folder(
            "お金の管理",
            [
                .folder(
                    "助成金_80万円",
                    [
                        .folder("10_検討中"), .folder("80_完了", [.folder("Acme 電球_1000円")]),
                        .folder(
                            "出張",
                            [.folder("20_申請済", [.folder("学会 札幌_50000円")]), .folder("80_精算済")]),
                    ])
            ])
        let ledger = Ledger.read(root: root)
        let budget = try #require(ledger.budgets.first)
        #expect(ledger.budgets.count == 1)
        #expect(budget.period == nil)
        #expect(budget.cases.map(\.flow) == [nil, "出張"])
        #expect(ledger.balance(of: budget)?.remaining == 749_000)
    }

    @Test("円が決まらない取引があると、残額は不完全になる", arguments: ["Acme 電球", "Acme 電球_$120", "Acme 電球_12800"])
    func missingYen(name: String) throws {
        let ledger = Ledger.read(root: budget([.folder("20_発注済", [.folder(name)]), .folder("80_完了")]))
        let balance = try #require(ledger.balance(of: ledger.budgets[0]))
        #expect(balance.remaining == 100_000)
        #expect(balance.uncounted == [path("2026年度", "科研費A_10万円", "20_発注済", name)])
    }

    @Test("複製らしい取引は数えず、知らせる")
    func copiedCase() throws {
        let ledger = Ledger.read(
            root: budget([
                .folder("20_発注済", [.folder("Acme 電球_500円"), .folder("Acme 電球_500円のコピー")]),
                .folder("80_完了"),
            ]))
        #expect(ledger.reviews.map(\.reason) == [.name(.possibleCopy)])
        let balance = try #require(ledger.balance(of: ledger.budgets[0]))
        #expect(balance.deducted == 500)
        #expect(balance.isIncomplete)
    }

    @Test("中を読めていない段階があると、残額は不完全になる")
    func unread() throws {
        let ledger = Ledger.read(root: budget([.unreadFolder("20_発注済"), .folder("80_完了")]))
        let stage = path("2026年度", "科研費A_10万円", "20_発注済")
        #expect(ledger.unread == [stage])
        #expect(ledger.balance(of: ledger.budgets[0])?.uncounted == [stage])
    }

    @Test("別の予算の読めないフォルダは、残額に影響しない")
    func unreadElsewhere() throws {
        let root = FolderNode.folder(
            "研究費",
            [.folder("科研費A_10万円", [.folder("20_発注済"), .folder("80_完了")]), .unreadFolder("科研費B_5万円")])
        let ledger = Ledger.read(root: root)
        #expect(ledger.unread == [path("科研費B_5万円")])
        #expect(ledger.balance(of: ledger.budgets[0])?.isIncomplete == false)
    }

    @Test("書き間違いらしい置き方を知らせ、残額を不完全にする")
    func misplaced() throws {
        let ledger = Ledger.read(
            root: budget([
                .folder("20_発注済", [.file("請求書.pdf"), .file(".DS_Store")]),
                .folder("80_完了"),
                .folder("受取済", [.folder("Acme 電球_500円")]),
                .folder("Acme 工具", [.file("invoice.pdf")]),
                .folder("カタログ集", [.file("一覧.txt")]),
            ]))
        let base = ["2026年度", "科研費A_10万円"]
        #expect(
            Set(ledger.reviews) == [
                Review(path: FolderPath(base + ["20_発注済", "請求書.pdf"]), reason: .looseDocument),
                Review(path: FolderPath(base + ["受取済"]), reason: .stageWithoutNumber),
                Review(path: FolderPath(base + ["Acme 工具"]), reason: .caseOutsideStage),
            ])
        #expect(ledger.others == [FolderPath(base + ["カタログ集"])])
        #expect(ledger.balance(of: ledger.budgets[0])?.uncounted.count == 3)
    }

    @Test(
        "段階の直下のファイルは、PDF でなくても知らせる",
        arguments: ["見積書.xlsx", "領収書.jpg", "見積書.pages", "拡張子なし", "メモ.txt"])
    func looseFiles(name: String) {
        let ledger = Ledger.read(
            root: budget([.folder("20_発注済", [.file(name), .file(".DS_Store")]), .folder("80_完了")]))
        #expect(
            ledger.reviews == [
                Review(path: path("2026年度", "科研費A_10万円", "20_発注済", name), reason: .looseDocument)
            ])
        #expect(ledger.balance(of: ledger.budgets[0])?.isIncomplete == true)
    }

    @Test("無い段階へ取引を移して段階と読まれても、中の書類から気付ける")
    func caseReadAsStage() {
        let ledger = Ledger.read(
            root: budget([
                .folder("20_発注済"), .folder("25_受取済", [.file("納品書.jpg")]), .folder("80_完了"),
            ]))
        #expect(ledger.reviews.map(\.reason) == [.looseDocument])
        #expect(ledger.balance(of: ledger.budgets[0])?.isIncomplete == true)
    }

    @Test(
        "取引の中の、別の取引らしいフォルダを知らせ、残額を不完全にする。日付だけのフォルダや対象外では知らせない",
        arguments: [
            ("電球_500円", true), ("机_900円", true), ("机_$120", true), ("机_900円_100円", true),
            ("控え", false), ("2026-12-22 納品", false), ("10_見積", false), ("_机_900円", false), ("_控え", false),
        ])
    func caseInsideCase(name: String, isReported: Bool) throws {
        let ledger = Ledger.read(
            root: budget([
                .folder("20_発注済", [.folder("電球_500円", [.folder(name), .file("控え_900円")])]), .folder("80_完了"),
            ]))
        let inner = path("2026年度", "科研費A_10万円", "20_発注済", "電球_500円", name)
        #expect(ledger.reviews == (isReported ? [Review(path: inner, reason: .caseInsideCase)] : []))
        // 対象外にしたものは、戻せるように残す。関係の無い `_控え` は並べない
        #expect(ledger.excluded == (name == "_机_900円" ? [inner] : []))
        let balance = try #require(ledger.balance(of: ledger.budgets[0]))
        #expect(balance.deducted == 500)
        #expect(balance.isIncomplete == isReported)
    }

    @Test("金額の無い取引も、大文字と小文字だけが違う同じ名前の取引に入れば知らせる")
    func sameNameInsideCase() {
        let ledger = Ledger.read(
            root: budget([.folder("20_(検討中)", [.folder("Cable", [.folder("cable")])]), .folder("80_完了")]))
        #expect(ledger.reviews.map(\.reason) == [.caseInsideCase])
    }

    @Test(
        "送り仮名や空白だけが違う段階を知らせる。残額は変えない",
        arguments: [
            ("発注済", "発注済み", true), ("支払い済", "支払済み", true), ("見積中", "見積 もり中", true), ("ABC確認", "abc確認", true),
            ("発注", "発注済", false), ("発注済", "発注中", false), ("確認した", "確認する", false), ("完了", "支払完了", false),
            ("みつもり", "はっちゅう", false), ("発注済", "発注済", false),
        ])
    func similarStages(first: String, second: String, isReported: Bool) throws {
        let ledger = Ledger.read(
            root: budget([
                .folder("20_\(first)", [.folder("電球_500円")]), .folder("25_\(second)"), .folder("80_完成"),
            ]))
        let name = try #require(Stage(folderName: "20_\(first)")).name
        #expect(
            ledger.reviews
                == (isReported
                    ? [
                        Review(
                            path: path("2026年度", "科研費A_10万円", "25_\(second)"),
                            reason: .similarStage(name: name))
                    ] : []))
        #expect(ledger.balance(of: ledger.budgets[0])?.isIncomplete == false)
    }

    @Test("流れが違えば、段階の名前が似ていても知らせない")
    func similarStagesInFlows() {
        let ledger = Ledger.read(
            root: .folder(
                "科研費A_10万円",
                [
                    .folder("20_発注済"), .folder("80_完了"),
                    .folder("出張", [.folder("20_発注済み"), .folder("80_完了")]),
                ]))
        #expect(ledger.budgets.first?.stages.count == 4)
        #expect(ledger.reviews.isEmpty)
    }

    @Test("似た名前の段階があっても、予算を変えられ、空のほうを消せる")
    func editsSimilarStages() throws {
        let ledger = Ledger.read(
            root: .folder(
                "研究費",
                [
                    .folder(
                        "科研費A_10万円",
                        [.folder("20_発注済", [.folder("電球_500円")]), .folder("25_発注済み"), .folder("80_完了")])
                ]))
        #expect(ledger.reviews.count == 1)
        #expect(Ledger.reads(ledger.budgets, rootName: "研究費"))
        let edit = BudgetEdit(ledger.budgets[0])
        #expect(edit.flows[0].stages.map { edit.canRemove($0, in: ledger) } == [false, true, true])
    }

    @Test("番号の範囲に関わる確認はせず、段階が 1 つしか無いことだけを知らせる")
    func stageReviews() {
        // 80 番台が無く、日付も予算の金額も無い
        let stages: [FolderNode] = [
            .folder("10_検討中"), .folder("30_受取済", [.folder("Acme 電球_500円")]),
        ]
        for name in ["科研費A_10万円", "予算未定"] {
            let ledger = Ledger.read(root: budget(stages, name: name))
            #expect(ledger.reviews.isEmpty)
            #expect(ledger.budgets.count == 1)
        }

        let single = Ledger.read(root: budget([.folder("10_資料")], name: "写真"))
        #expect(single.reviews.map(\.reason) == [.singleStage])
        #expect(single.budgets.isEmpty)
    }

    @Test("同じまとまりの同名の取引だけを重複として知らせる")
    func duplicates() {
        let stages: [FolderNode] = [
            .folder("10_検討中", [.folder("2026-12-22_Acme 電球_500円")]),
            .folder("80_完了", [.folder("2026-12-22_Acme 電球_500円")]),
        ]
        let once: [FolderNode] = [.folder("10_検討中"), .folder("80_完了", [.folder("2026-12-22_Acme 電球_500円")])]
        let root = FolderNode.folder(
            "研究費",
            [
                .folder("2026年度", [.folder("科研費A_10万円", stages)]),
                .folder("2027年度", [.folder("科研費A_10万円", once)]),
            ])
        let reviews = Ledger.read(root: root).reviews
        #expect(reviews.map(\.reason) == [.duplicateName, .duplicateName])
        #expect(reviews.allSatisfy { $0.path.components.first == "2026年度" })
    }

    @Test("大文字と小文字だけが違う取引も、作るときと同じように重複とみなす")
    func duplicatesIgnoringCase() {
        let root = FolderNode.folder(
            "研究費",
            [
                .folder(
                    "2026年度",
                    [
                        .folder(
                            "科研費A_10万円",
                            [
                                .folder("10_発注済", [.folder("Cable_500円"), .folder("Cable 2_500円")]),
                                .folder("20_完了", [.folder("cable_500円")]),
                            ])
                    ]),
                .folder(
                    "2027年度",
                    [
                        .folder(
                            "科研費A_10万円", [.folder("10_発注済"), .folder("20_完了", [.folder("CABLE_500円")])])
                    ]),
            ])
        let budget = ["2026年度", "科研費A_10万円"]
        #expect(
            Ledger.read(root: root).reviews == [
                Review(path: FolderPath(budget + ["10_発注済", "Cable_500円"]), reason: .duplicateName),
                Review(path: FolderPath(budget + ["20_完了", "cable_500円"]), reason: .duplicateName),
            ])
    }

    @Test(
        "書類らしい名前のものが入ったフォルダは、段階に入っていない取引として知らせる",
        arguments: [
            "packingslip.pdf", "Packing Slip.pdf", "quotation.pdf", "Estimate 0001.pdf", "Delivery Note.pdf",
            "請　求　書.pdf", "領収証.pdf", "請求.pdf", "見積依頼.pdf", "納品.pdf",
        ])
    func documentOutsideStage(name: String) {
        let ledger = Ledger.read(
            root: budget([.folder("20_発注済"), .folder("80_完了"), .folder("Acme 工具", [.file(name)])]))
        #expect(ledger.reviews.map(\.reason) == [.caseOutsideStage])
        #expect(ledger.others.isEmpty)
        #expect(ledger.balance(of: ledger.budgets[0])?.isIncomplete == true)
    }

    @Test("書類らしい名前のフォルダが並んでいても、中の流れの取引を数え続ける", arguments: ["quotation.pdf", "一覧.txt", "invoice.pdf"])
    func flowBesideDocuments(name: String) {
        // まとまりがあると、階層が深すぎて、もともと流れを探さない
        let budget = FolderNode.folder(
            "科研費A_10万円",
            [
                .folder("20_発注済"), .folder("80_完了"),
                .folder(
                    "海外",
                    [
                        .folder("資料", [.file(name)]),
                        .folder("外貨", [.folder("10_発注済", [.folder("机_900円")]), .folder("20_完了")]),
                    ]),
            ])
        let ledger = Ledger.read(root: .folder("研究費", [budget]))
        #expect(ledger.balance(of: ledger.budgets[0])?.deducted == 900)
    }

    @Test("流れを探さない深さにあれば、読めない額があることを知らせる")
    func flowTooDeep() {
        let flow = FolderNode.folder(
            "外貨", [.folder("10_発注済", [.folder("机_900円")]), .folder("20_完了")])
        let ledger = Ledger.read(
            root: budget([
                .folder("20_発注済"), .folder("80_完了"),
                .folder("海外", [.folder("資料", [.file("quotation.pdf")]), flow]),
            ]))
        #expect(ledger.reviews.map(\.reason) == [.stageWithoutNumber])
        #expect(ledger.balance(of: ledger.budgets[0])?.isIncomplete == true)
    }

    @Test("番号を付け忘れた段階の取引は、中に番号の付いたフォルダが並んでいても、流れとみなさない")
    func numberedFoldersInCase() {
        let folders: [FolderNode] = [.folder("10_見積", [.folder("机_900円")]), .folder("20_写真")]
        let budget = FolderNode.folder(
            "科研費A_10万円",
            [
                .folder("20_発注済"), .folder("80_完了"), .folder("受取済", [.folder("電球_500円", folders)]),
                .folder("控え", [.folder("資料", [.file("invoice.pdf")] + [folders[1], .folder("30_図")])]),
            ])
        let ledger = Ledger.read(root: .folder("研究費", [budget]))
        #expect(
            ledger.reviews == [
                Review(path: path("科研費A_10万円", "受取済"), reason: .stageWithoutNumber),
                Review(path: path("科研費A_10万円", "控え"), reason: .stageWithoutNumber),
            ])
        #expect(ledger.budgets.count == 1)
    }

    @Test("関係なさそうなフォルダは、一番上の 1 件だけを残す")
    func others() {
        let root = FolderNode.folder(
            "研究費", [.folder("写真", [.folder("春", [.folder("桜")]), .folder("夏")]), .folder("2026年度")])
        let ledger = Ledger.read(root: root)
        #expect(ledger.others == [path("写真"), path("2026年度")])
        #expect(ledger.reviews.isEmpty)
    }

    @Test("先頭に _ の付いたものは、取引にも確認にも出さず、対象外として残す")
    func excluded() {
        let root = budget([
            .folder(
                "20_発注済",
                [.folder("_カタログ集"), .folder("Acme 電球_500円"), .file("_控え.pdf"), .file("_控え.txt")]),
            .folder("80_完了"), .folder("＿Acme 工具_800円"), .folder("_90_見送り", [.folder("机_900円")]),
        ])
        let ledger = Ledger.read(root: root)
        let base = ["2026年度", "科研費A_10万円"]
        #expect(ledger.budgets[0].cases.map(\.name.title) == ["Acme 電球"])
        #expect(ledger.budgets[0].stages.map(\.stage.name) == ["発注済", "完了"])
        #expect(ledger.reviews.isEmpty)
        #expect(ledger.others.isEmpty)
        #expect(ledger.balance(of: ledger.budgets[0])?.isIncomplete == false)
        #expect(
            Set(ledger.excluded)
                == Set(
                    [
                        ["20_発注済", "_カタログ集"], ["20_発注済", "_控え.pdf"], ["20_発注済", "_控え.txt"],
                        ["＿Acme 工具_800円"], ["_90_見送り"],
                    ].map { FolderPath(base + $0) }))
    }

    @Test("予算がすべて対象外でも、対象に戻せるように残す")
    func excludedBudget() {
        let stages = [FolderNode.folder("10_検討中"), .folder("80_完了")]
        let ledger = Ledger.read(
            root: .folder("_研究費", [.folder("2026年度", [.folder("_科研費A_10万円", stages)]), .folder("_控え")]))
        #expect(ledger.budgets.isEmpty)
        #expect(ledger.excluded == [path("_控え"), path("2026年度", "_科研費A_10万円")])
    }

    @Test(
        "印を付け外しする。外すと名前が無くなるか隠れるものと、変わらないものは nil",
        arguments: [
            ("写真", true, "_写真"), ("_写真", true, nil), ("_写真", false, "写真"), ("＿_写真", false, "写真"),
            ("写真", false, nil), ("_", false, nil), ("__ ", false, nil), ("_.git", false, nil),
        ] as [(String, Bool, String?)])
    func mark(name: String, isExcluded: Bool, expected: String?) {
        let new = FolderPath(["2026年度", name]).marked(asExcluded: isExcluded)
        #expect(new == expected.map { FolderPath(["2026年度", $0]) })
        #expect(FolderPath().marked(asExcluded: isExcluded) == nil)
    }
}
