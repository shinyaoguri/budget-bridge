import Testing

@testable import BudgetBridgeCore

@Suite struct StageTests {
    @Test("10〜99 の番号を段階として読む", arguments: [10, 99])
    func numbers(number: Int) { #expect(Stage(folderName: "\(number)_段階")?.number == number) }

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

    @Test("番号の後ろの英字 1 文字を枝として読み、名前には含めない", arguments: ["30a_発注済", "３０ａ＿発注済", "30a_ 発注済 "])
    func branch(folderName: String) throws {
        let stage = try #require(Stage(folderName: folderName))
        #expect(stage.number == 30)
        #expect(stage.branch == "a")
        #expect(stage.name == "発注済")
    }

    @Test(
        "名前の始まりの英字は、枝と取り違えない",
        arguments: [
            ("30A4用紙", "A4用紙"), ("30A_発注済", "A_発注済"), ("30a 発注済", "a 発注済"), ("30ab_発注済", "ab_発注済"),
            ("30_a_発注済", "a_発注済"), ("30é_発注済", "é_発注済"), ("30_発注済", "発注済"),
        ])
    func notBranch(folderName: String, name: String) throws {
        let stage = try #require(Stage(folderName: folderName))
        #expect(stage.branch == nil)
        #expect(stage.name == name)
    }

    @Test(
        "段階ではない名前は読まない",
        arguments: [
            "", "30", "30_", "30a_", "発注済",
            // 番号の範囲の外と、2 桁でないもの
            "09_準備", "3_発注済", "300_発注済",
            // 日付や数量
            "10月分", "12-22", "20個入り", "2026年度",
        ])
    func rejects(folderName: String) {
        #expect(Stage(folderName: folderName) == nil)
    }
}
