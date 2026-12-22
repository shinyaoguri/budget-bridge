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
                            .folder("10_検討中", [.folder("Acme モニタ 27インチ_約40000円")]),
                            .folder(
                                "20_発注済",
                                [
                                    .folder("2026-12-22_Acme フィラメント 白 1kg_12800円"),
                                    .folder("2026-12-20_Acme 解析ソフト_$120_約18000円+500円"),
                                ]),
                            .folder("80_完了", [.folder("2026-11-01_Acme 電球_1200円")]),
                            .folder("90_見送り", [.folder("Acme 椅子_30000円")]),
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
        #expect(balance.settled == 1_200)
        #expect(balance.pending == 31_300)
        #expect(balance.considering == 40_000)
        #expect(balance.remaining == 1_167_500)
        #expect(balance.remainingIfPurchased == 1_127_500)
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

    @Test("円が決まらない案件があると、残額は不完全になる", arguments: ["Acme 電球", "Acme 電球_$120", "Acme 電球_12800"])
    func missingYen(name: String) throws {
        let ledger = Ledger.read(root: budget([.folder("20_発注済", [.folder(name)]), .folder("80_完了")]))
        let balance = try #require(ledger.balance(of: ledger.budgets[0]))
        #expect(balance.remaining == 100_000)
        #expect(balance.uncounted == [path("2026年度", "科研費A_10万円", "20_発注済", name)])
    }

    @Test("検討中と見送りの金額が無くても、残額は完全なまま")
    func irrelevantMissingYen() throws {
        let ledger = Ledger.read(
            root: budget([
                .folder("10_検討中", [.folder("Acme 電球")]), .folder("80_完了"),
                .folder("90_見送り", [.folder("Acme 椅子")]),
            ]))
        #expect(ledger.balance(of: ledger.budgets[0])?.isIncomplete == false)
    }

    @Test("複製らしい案件は数えず、知らせる")
    func copiedCase() throws {
        let ledger = Ledger.read(
            root: budget([
                .folder("20_発注済", [.folder("Acme 電球_500円"), .folder("Acme 電球_500円のコピー")]),
                .folder("80_完了"),
            ]))
        #expect(ledger.reviews.map(\.reason) == [.name(.possibleCopy)])
        let balance = try #require(ledger.balance(of: ledger.budgets[0]))
        #expect(balance.pending == 500)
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

    @Test("完了の段階が無い・段階が 1 つしか無いことを知らせる")
    func incompleteStages() {
        let noCompleted = Ledger.read(root: budget([.folder("10_検討中"), .folder("20_発注済")]))
        #expect(noCompleted.reviews.map(\.reason) == [.noCompletedStage])
        #expect(noCompleted.budgets.count == 1)

        let single = Ledger.read(root: budget([.folder("10_資料")], name: "写真"))
        #expect(single.reviews.map(\.reason) == [.singleStage])
        #expect(single.budgets.isEmpty)
    }

    @Test("金額の無い予算のまま手続きが進むと知らせる")
    func noBudgetAmount() {
        let ledger = Ledger.read(
            root: budget(
                [
                    .folder("10_検討中", [.folder("Acme 工具")]), .folder("20_発注済", [.folder("Acme 電球_500円")]),
                    .folder("80_完了"),
                ], name: "予算未定"))
        #expect(
            ledger.reviews == [
                Review(path: path("2026年度", "予算未定", "20_発注済", "Acme 電球_500円"), reason: .noBudgetAmount)
            ])
    }

    @Test("同じまとまりの同名の案件だけを重複として知らせる")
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

    @Test("関係なさそうなフォルダは、一番上の 1 件だけを残す")
    func others() {
        let root = FolderNode.folder(
            "研究費", [.folder("写真", [.folder("春", [.folder("桜")]), .folder("夏")]), .folder("2026年度")])
        let ledger = Ledger.read(root: root)
        #expect(ledger.others == [path("写真"), path("2026年度")])
        #expect(ledger.reviews.isEmpty)
    }

    @Test("対象外にしたフォルダは、案件にも確認にも出ない")
    func excluded() {
        let root = budget([
            .folder("20_発注済", [.folder("カタログ集"), .folder("Acme 電球_500円")]), .folder("80_完了"),
            .folder("Acme 工具_800円"),
        ])
        let base = ["2026年度", "科研費A_10万円"]
        let ledger = Ledger.read(
            root: root,
            excluded: [FolderPath(base + ["20_発注済", "カタログ集"]), FolderPath(base + ["Acme 工具_800円"])])
        #expect(ledger.budgets[0].cases.map(\.name.title) == ["Acme 電球"])
        #expect(ledger.reviews.isEmpty)
        #expect(ledger.balance(of: ledger.budgets[0])?.isIncomplete == false)
    }
}
