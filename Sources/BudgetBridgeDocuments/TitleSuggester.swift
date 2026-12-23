import Foundation
import FoundationModels

/// macOS に内蔵の言語モデルで、書類から件名の案を作る。書類は外部へ送らない
public enum TitleSuggester {
    @Generable
    struct Purchase {
        @Guide(
            description: "買った品目の名前。書類の明細 1 行につき 1 つ。金額は含めない。品目が無ければ空にする",
            .maximumCount(TitleSuggester.maxItems))
        let items: [String]
    }

    /// 内蔵モデルが一度に読める量に収める
    private static let maxLetters = 1_500
    /// 品目が多いほど答えに時間がかかるので、ここで打ち切る
    static let maxItems = 20

    public static var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    public static func title(for text: DocumentText) async throws -> String {
        // 件名をそのまま書かせると、品目の数を間違え、指示文の例を写す。品目を挙げさせ、数えるのはこちらで行う
        let session = LanguageModelSession(
            instructions: """
                書類の文字を読み、買った品目を、書類にある順にすべて挙げる。
                品目の名前には、メーカー、製品名、型番、仕様、数量を残し、宣伝の言葉、金額、日付、宛名、店の名前は書かない。1 つ 30 文字以内。
                送料、手数料、税、小計、合計は品目ではないので挙げない。
                """)
        let whole = text.lines.joined(separator: "\n")
        let answer = try await session.respond(
            to: String(whole.prefix(maxLetters)), generating: Purchase.self,
            // 同じ書類には同じ案を出す
            options: GenerationOptions(temperature: 0))
        return title(of: answer.content.items, isComplete: whole.count <= maxLetters)
    }

    /// 残りの数が分からないときは、数を書かない
    ///
    /// - Parameter isComplete: 書類を最後まで読ませたか
    static func title(of items: [String], isComplete: Bool) -> String {
        let names = items.map(firstLine).filter { !$0.isEmpty }
        guard let main = names.first else { return "" }
        guard names.count > 1 else { return main }
        return isComplete && items.count < maxItems ? "\(main) ほか\(names.count - 1)点" : "\(main) ほか"
    }

    private static func firstLine(_ text: String) -> String {
        let marks = CharacterSet.whitespaces.union(CharacterSet(charactersIn: "「」\"。"))
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: marks) }
        return lines.first { !$0.isEmpty } ?? ""
    }
}
