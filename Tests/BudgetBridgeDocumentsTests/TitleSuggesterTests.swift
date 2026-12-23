import Testing

@testable import BudgetBridgeDocuments

/// 内蔵モデルは CI で使えないので、答えから件名を作る規則だけを確かめる
@Suite struct TitleSuggesterTests {
    @Test("品目が一つなら点数を書かない") func singleItem() {
        #expect(TitleSuggester.title(of: ["架空のハブ HX-700"], isComplete: true) == "架空のハブ HX-700")
        #expect(TitleSuggester.title(of: ["架空のハブ HX-700"], isComplete: false) == "架空のハブ HX-700")
    }

    @Test("残りの品目を数える", arguments: [(2, "品目1 ほか1点"), (3, "品目1 ほか2点"), (19, "品目1 ほか18点")])
    func countsRest(count: Int, title: String) {
        #expect(TitleSuggester.title(of: (1...count).map { "品目\($0)" }, isComplete: true) == title)
    }

    @Test("途中までしか読んでいなければ点数を書かない") func unknownRest() {
        #expect(TitleSuggester.title(of: ["品目1", "品目2"], isComplete: false) == "品目1 ほか")
        // 上限まで挙がったときは、打ち切られていて、まだ続きがあるかもしれない
        let most = (1...TitleSuggester.maxItems).map { "品目\($0)" }
        #expect(TitleSuggester.title(of: most, isComplete: true) == "品目1 ほか")
    }

    @Test("空の品目は数えない") func emptyItems() {
        #expect(TitleSuggester.title(of: ["", "「品目1」", " \n", "品目2。"], isComplete: true) == "品目1 ほか1点")
        #expect(TitleSuggester.title(of: [], isComplete: true) == "")
        #expect(TitleSuggester.title(of: [" "], isComplete: true) == "")
    }

    @Test("改行の後は捨てる") func lineBreaks() {
        #expect(TitleSuggester.title(of: ["\n品目1\n説明"], isComplete: true) == "品目1")
    }
}
