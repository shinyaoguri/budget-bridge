import Testing

@testable import BudgetBridgeCore

@Suite struct StageTests {
    @Test(
        "番号の範囲が段階の意味を決める",
        arguments: [
            (10, Stage.Phase.considering), (19, .considering),
            (20, .inProgress), (79, .inProgress),
            (80, .completed), (89, .completed),
            (90, .dismissed), (99, .dismissed),
        ])
    func phase(number: Int, expected: Stage.Phase) {
        #expect(Stage(folderName: "\(number)_段階")?.phase == expected)
    }

    @Test(
        "区切りや全角の違いは同じ段階として読む",
        arguments: ["30_発注済", "30 発注済", "30発注済", "30-発注済", "３０＿発注済", " 30_発注済 "])
    func lenientSeparators(folderName: String) throws {
        let stage = try #require(Stage(folderName: folderName))
        #expect(stage.number == 30)
        #expect(stage.name == "発注済")
    }

    @Test("漢数字は番号とみなさない")
    func kanjiNumerals() {
        #expect(Stage(folderName: "30-一次発注")?.name == "一次発注")
        #expect(Stage(folderName: "三十_発注済") == nil)
    }

    @Test(
        "段階ではない名前は読まない",
        arguments: [
            "", "30", "30_", "発注済",
            // 番号の範囲の外と、2 桁でないもの
            "09_準備", "3_発注済", "300_発注済",
            // 日付や数量
            "10月分", "12-22", "20個入り", "2026年度",
        ])
    func rejects(folderName: String) {
        #expect(Stage(folderName: folderName) == nil)
    }
}
