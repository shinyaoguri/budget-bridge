import Foundation
import Testing

@testable import BudgetBridgeCore

@Suite struct CaseNameTests {
    private static let date = CalendarDate(year: 2026, month: 12, day: 22)
    private static let title = "Acme PLAフィラメント 1.75mm 白 1kg"
    private static let full = CaseName(
        date: date, title: title, amount: Amount(parts: [12_800]), labels: ["展示"])

    @Test(
        "順番・区切り・全角が違っても同じ内容に読む",
        arguments: [
            "2026-12-22_Acme PLAフィラメント 1.75mm 白 1kg_12800円_#展示",
            "20261222_Acme PLAフィラメント 1.75mm 白 1kg_12,800円_#展示",
            "2026-12-22 Acme PLAフィラメント 1.75mm 白 1kg ¥12,800 #展示",
            "Acme PLAフィラメント 1.75mm 白 1kg_#展示_12800円_2026.12.22",
            "２０２６-１２-２２＿Acme PLAフィラメント 1.75mm 白 1kg＿１２８００円＿＃展示",
        ])
    func lenient(folderName: String) {
        let reading = CaseName.read(folderName)
        #expect(reading.name == Self.full)
        #expect(reading.issues.isEmpty)
    }

    @Test("件名だけでも案件になる")
    func titleOnly() {
        let reading = CaseName.read(Self.title)
        #expect(reading.name == CaseName(title: Self.title))
        #expect(reading.issues.isEmpty)
    }

    @Test(
        "件名の途中や番号は、金額やラベルと取り違えない",
        arguments: [
            "Acme 1000円カット用 はさみ", "Acme 収納ボックス #7 幅20", "Acme 収納ボックス #7",
            "Acme C# 入門", "Acme ケーブル 2", "Acme ケーブル (2)", "Acme 工具 12800", "12800",
            "Acme ねじ 100PCS",
        ])
    func keepsTitle(folderName: String) {
        let reading = CaseName.read(folderName)
        #expect(reading.name == CaseName(title: folderName))
        #expect(reading.issues.isEmpty)
    }

    @Test("漢数字で始まる件名やラベルを、数と取り違えない")
    func kanjiNumerals() {
        #expect(CaseName.read("Acme 三脚_一万円").name.amount == nil)
        #expect(CaseName.read("Acme 三脚_500円 #三").name.labels == ["三"])
        #expect(CaseName.read("Acme 電球 #三").name.labels == ["三"])
    }

    @Test("件名の文字は、全角もそのまま残す")
    func keepsOriginalCharacters() {
        #expect(CaseName.read("Ａｃｍｅ　電球_１２８００円").name.title == "Ａｃｍｅ　電球")
    }

    @Test("件名に続けて書いた ¥ の金額を読む")
    func attachedYen() {
        let reading = CaseName.read("Acme 電球 2個入¥1682")
        #expect(reading.name == CaseName(title: "Acme 電球 2個入", amount: Amount(parts: [1_682])))
    }

    @Test("外貨は円と並べて読む")
    func foreign() {
        let reading = CaseName.read("Acme 解析ソフト_$120_約18000円")
        #expect(reading.name.foreignAmount == ForeignAmount(currency: "USD", value: 120))
        #expect(reading.name.amount == Amount(parts: [18_000], isApproximate: true))
        #expect(reading.issues.isEmpty)
    }

    @Test("分解された濁点 (NFD) でも同じに読む")
    func decomposed() {
        let name = "Acme ガムテープ_500円_#デモ"
        #expect(CaseName.read(name.decomposedStringWithCanonicalMapping) == CaseName.read(name))
        #expect(CaseName.read(name).name.labels == ["デモ"])
    }

    @Test("迷うものは推測せず、確かめたいこととして残す")
    func issues() throws {
        let two = CaseName.read("Acme 電球_500円_800円")
        #expect(two.name.amount == nil)
        #expect(
            two.issues == [
                .multipleAmounts([
                    try #require(Amount(parts: [500])), try #require(Amount(parts: [800])),
                ])
            ])

        #expect(CaseName.read("2026-02-30_Acme 電球").issues == [.impossibleDate("2026-02-30")])
        #expect(CaseName.read("20261340_Acme 電球").issues == [.impossibleDate("20261340")])
        #expect(CaseName.read("2026-12-22_500円").issues == [.missingTitle])
        #expect(CaseName.read("").issues == [.missingTitle])
        #expect(CaseName.read("Acme 電球_$5_$8").issues.count == 1)
    }

    @Test("金額らしいのに読めないものを知らせる", arguments: ["12800", "120万", "12,80円"])
    func unclearAmount(text: String) {
        let reading = CaseName.read("Acme 電球_\(text)")
        #expect(reading.name.amount == nil)
        #expect(reading.issues == [.unclearAmount(text)])
    }

    @Test(
        "空けてある記号で始まる区間は、位置に関わらず知らせる。金額は読めるようにする",
        arguments: [
            ("@山田_500円", "@山田"), ("電球_@山田_500円", "@山田"), ("2026-12-22 !急ぎ 500円", "!急ぎ"),
            ("電球_=A-1_500円", "=A-1"), ("電球_%10_500円", "%10"), ("電球_&机_500円", "&机"),
            ("電球_+送料_500円", "+送料"), ("電球_~3月_500円", "~3月"), ("電球_＠山田_500円", "＠山田"),
        ])
    func reserved(folderName: String, token: String) {
        let reading = CaseName.read(folderName)
        #expect(reading.issues == [.reserved(token)])
        #expect(reading.name.amount == Amount(parts: [500]))
        #expect(CaseName.tidied(folderName) == nil)
    }

    @Test("記号が始まりでなければ、件名の一部として読む", arguments: ["C++ 入門", "割引 50%", "A&B 電球", "山田@研究室", "机 +椅子", "-5度用 手袋"])
    func notReserved(folderName: String) {
        #expect(CaseName.read(folderName) == .init(name: CaseName(title: folderName), issues: []))
    }

    @Test("空けてある記号で始まる件名は書かない", arguments: ["@山田", "＋送料", "電球_=1"])
    func refusesReserved(title: String) {
        #expect(CaseName(title: title, amount: Amount(parts: [500])).folderName == nil)
    }

    @Test(
        "複製の印を見つけ、金額は読めるようにする",
        arguments: [
            "Acme 電球_500円のコピー", "Acme 電球_500円のコピー 2", "Acme 電球_500円 copy",
            "Acme 電球_500円 (1)", "Acme 電球_500円 2",
        ])
    func copies(folderName: String) {
        let reading = CaseName.read(folderName)
        #expect(reading.issues == [.possibleCopy])
        #expect(reading.name == CaseName(title: "Acme 電球", amount: Amount(parts: [500])))
    }

    @Test(
        "標準の形へ書き戻し、読み直しても同じになる",
        arguments: [
            (full, "2026-12-22_Acme PLAフィラメント 1.75mm 白 1kg_12800円_#展示"),
            (CaseName(title: "Acme 電球"), "Acme 電球"),
            (
                CaseName(
                    title: "Acme 解析ソフト", foreignAmount: ForeignAmount(currency: "USD", value: 120),
                    amount: Amount(parts: [15_000, 500], isApproximate: true), labels: ["展示", "授業"]),
                "Acme 解析ソフト_$120_約15000円+500円_#展示 #授業"
            ),
        ])
    func roundTrip(name: CaseName, expected: String) {
        #expect(name.folderName == expected)
        #expect(CaseName.read(expected).name == name)
    }

    @Test(
        "別の意味に読まれる名前は書き出さない",
        arguments: [
            CaseName(title: ""), CaseName(title: "Acme 電球 500円"), CaseName(title: "2026-12-22"),
            CaseName(title: "Acme 電球", labels: ["展示 会場"]),
        ])
    func refusesAmbiguousName(name: CaseName) {
        #expect(name.folderName == nil)
    }

    @Test("暦に無い日付は作れない")
    func calendar() {
        #expect(CalendarDate(year: 2028, month: 2, day: 29) != nil)
        #expect(CalendarDate(year: 2027, month: 2, day: 29) == nil)
        #expect(CalendarDate(year: 2026, month: 4, day: 31) == nil)
        #expect(CalendarDate(year: 2026, month: 0, day: 1) == nil)
    }

    @Test(
        "予算の名前と金額を読む",
        arguments: [
            ("科研費A_120万円", "科研費A", 1_200_000), ("科研費A 1,200,000円", "科研費A", 1_200_000),
            ("共同研究_B_50万円", "共同研究_B", 500_000), ("予算未定", "予算未定", nil),
            ("120万円", "120万円", nil),
        ] as [(String, String, Int?)])
    func budget(folderName: String, name: String, yen: Int?) {
        let budget = BudgetName(folderName: folderName)
        #expect(budget.name == name)
        #expect(budget.amount?.yen == yen)
    }
}
