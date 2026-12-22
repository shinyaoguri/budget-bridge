import Testing

@testable import BudgetBridgeCore

@Suite struct MoveTests {
    private let ledger = Ledger.read(
        root: .folder(
            "研究費",
            [
                .folder(
                    "科研費A_10万円",
                    [
                        .folder("10_検討中", [.folder("電球_500円")]), .folder("20_発注済"), .folder("80_完了"),
                        .folder(
                            "出張",
                            [
                                .folder("20_申請済", [.folder("宿_900円")]), .folder("30_発注済"),
                                .folder("80_完了"),
                            ]),
                    ]),
                .folder(
                    "科研費B_10万円",
                    [
                        .folder("物品", [.folder("15_検討中"), .folder("20_発注済"), .folder("80_完了")]),
                        .folder("出張", [.folder("20_申請済"), .folder("30_発注済"), .folder("80_完了")]),
                    ]),
                .folder(
                    "科研費C_10万円",
                    [
                        .folder("10_検討中", [.folder("本棚_800円")]), .folder("20_発注済"),
                        .folder("25_発注済", [.folder("机_700円")]), .folder("80_完了"),
                    ]),
            ]))

    private static let a = FolderPath(["科研費A_10万円"])
    private static let b = FolderPath(["科研費B_10万円"])
    private static let c = FolderPath(["科研費C_10万円"])
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])
    private static let hotel = FolderPath(["科研費A_10万円", "出張", "20_申請済", "宿_900円"])

    private func column(_ folderName: String) throws -> Board.Column.ID {
        Board.Column.ID(try #require(Stage(folderName: folderName)))
    }

    @Test("同じ予算の同じ流れにある段階へ、名前を変えずに移す")
    func withinFlow() throws {
        let bulb = try #require(try ledger.move(Self.bulb, to: column("20_発注済"), inBudget: Self.a))
        #expect(bulb.stage == FolderPath(["科研費A_10万円", "20_発注済"]))
        #expect(bulb.result == FolderPath(["科研費A_10万円", "20_発注済", "電球_500円"]))
        let hotel = try #require(try ledger.move(Self.hotel, to: column("20_発注済"), inBudget: Self.a))
        #expect(hotel.stage == FolderPath(["科研費A_10万円", "出張", "30_発注済"]))
    }

    @Test("すでにその段階にあれば動かさない")
    func alreadyThere() throws {
        #expect(try ledger.move(Self.bulb, to: column("10_検討中"), inBudget: Self.a) == nil)
        let desk = FolderPath(["科研費C_10万円", "25_発注済", "机_700円"])
        #expect(try ledger.move(desk, to: column("20_発注済"), inBudget: Self.c) == nil)
    }

    @Test("同じ予算では、別の流れの段階へは移さない")
    func otherFlow() throws {
        #expect(throws: MoveProblem.noStage(budget: "科研費A", stage: "申請済")) {
            try ledger.move(Self.bulb, to: column("20_申請済"), inBudget: Self.a)
        }
    }

    @Test("別の予算へは、同じ流れを優先し、無ければ 1 つに決まる段階へ移す")
    func otherBudget() throws {
        let hotel = try #require(try ledger.move(Self.hotel, to: column("20_発注済"), inBudget: Self.b))
        #expect(hotel.stage == FolderPath(["科研費B_10万円", "出張", "30_発注済"]))
        let bulb = try #require(try ledger.move(Self.bulb, to: column("10_検討中"), inBudget: Self.b))
        #expect(bulb.stage == FolderPath(["科研費B_10万円", "物品", "15_検討中"]))
    }

    @Test("候補が 2 つあれば、選ばずに知らせる")
    func ambiguous() throws {
        #expect(throws: MoveProblem.ambiguousStage(budget: "科研費B", stage: "発注済")) {
            try ledger.move(Self.bulb, to: column("20_発注済"), inBudget: Self.b)
        }
        let shelf = FolderPath(["科研費C_10万円", "10_検討中", "本棚_800円"])
        #expect(throws: MoveProblem.ambiguousStage(budget: "科研費C", stage: "発注済")) {
            try ledger.move(shelf, to: column("20_発注済"), inBudget: Self.c)
        }
    }

    @Test("名前が同じでも、残額への効き方が違う段階へは移さない")
    func otherPhase() throws {
        #expect(throws: MoveProblem.noStage(budget: "科研費A", stage: "完了")) {
            try ledger.move(Self.bulb, to: column("70_完了"), inBudget: Self.a)
        }
    }

    @Test("案件や予算が見つからなければ知らせる")
    func missing() throws {
        let gone = FolderPath(["科研費A_10万円", "10_検討中", "無い"])
        #expect(throws: MoveProblem.notFound) {
            try ledger.move(gone, to: column("20_発注済"), inBudget: Self.a)
        }
        #expect(throws: MoveProblem.notFound) {
            try ledger.move(Self.bulb, to: column("20_発注済"), inBudget: FolderPath(["無い"]))
        }
    }
}

@Suite struct MissingDateTests {
    private func reviews(_ stage: String, _ name: String) -> [Review.Reason] {
        Ledger.read(root: .folder("科研費A_10万円", [.folder(stage, [.folder(name)]), .folder("89_完了")]))
            .reviews.map(\.reason)
    }

    @Test("30 番台から完了までの、日付の無い案件に印を付ける", arguments: ["30_受取済", "79_提出済", "80_確認済"])
    func flagged(stage: String) { #expect(reviews(stage, "電球_500円") == [.missingDate]) }

    @Test("発注済まで・見送り・日付があるものには付けない")
    func notFlagged() {
        #expect(reviews("29_発注済", "電球_500円").isEmpty)
        #expect(reviews("90_見送り", "電球_500円").isEmpty)
        #expect(reviews("30_受取済", "2026-12-22_電球_500円").isEmpty)
    }

    @Test("暦に無い日付は、そのことだけを知らせる")
    func impossibleDate() {
        #expect(reviews("30_受取済", "2026-02-30_電球_500円") == [.name(.impossibleDate("2026-02-30"))])
    }
}
