import Foundation
import Testing

@testable import BudgetBridgeCore

@Suite struct AmountTests {
    @Test(
        "円の金額を読む",
        arguments: [
            ("12800円", 12_800), ("12,800円", 12_800), ("¥12800", 12_800), ("￥12,800", 12_800),
            ("１２８００円", 12_800), ("0円", 0),
            ("120万円", 1_200_000), ("1.5万円", 15_000), ("¥120万", 1_200_000),
            ("999999999999円", 999_999_999_999),
        ])
    func reads(text: String, yen: Int) throws {
        let amount = try #require(Amount(text: text))
        #expect(amount.yen == yen)
        #expect(!amount.isApproximate)
    }

    @Test("約の付いた金額は未確定になる", arguments: ["約12800円", "約¥12,800"])
    func approximate(text: String) throws {
        let amount = try #require(Amount(text: text))
        #expect(amount.yen == 12_800)
        #expect(amount.isApproximate)
        #expect(amount.text == "約12800円")
    }

    @Test("足し算は合計し、内訳を残す", arguments: ["15000円+500円", "15,000円＋500円", "15000円 + 500円"])
    func sum(text: String) throws {
        let amount = try #require(Amount(text: text))
        #expect(amount.yen == 15_500)
        #expect(amount.parts == [15_000, 500])
        #expect(amount.text == "15000円+500円")
    }

    @Test(
        "金額として決められないものは読まない",
        arguments: [
            "", "円", "約", "12800", "120万", "12,80円", "12.5円", "1.00001万円", "-500円",
            "12800円+", "12800円+500", "12800円引き", "1000000000000円", "99999999999999999999円", "$120",
        ])
    func rejects(text: String) {
        #expect(Amount(text: text) == nil)
    }

    @Test(
        "外貨を読む",
        arguments: [
            ("$120", "USD", "120", "$120"), ("120ドル", "USD", "120", "$120"),
            ("120USD", "USD", "120", "$120"), ("120 usd", "USD", "120", "$120"),
            ("$1,200.5", "USD", "1200.5", "$1200.5"), ("€99", "EUR", "99", "99EUR"),
            ("120AUD", "AUD", "120", "120AUD"),
        ])
    func foreign(text: String, currency: String, value: String, standard: String) throws {
        let amount = try #require(ForeignAmount(text: text))
        #expect(amount.currency == currency)
        #expect(amount.value == Decimal(string: value))
        #expect(amount.text == standard)
    }

    @Test("数量や円は外貨とみなさない", arguments: ["100PCS", "120", "$", "120円", "2TB", "$12,00"])
    func rejectsForeign(text: String) {
        #expect(ForeignAmount(text: text) == nil)
    }
}
