import Foundation
import FoundationModels

/// macOS に内蔵の言語モデルで、書類から件名の案を作る。書類は外部へ送らない
public enum TitleSuggester {
    public static var isAvailable: Bool { SystemLanguageModel.default.isAvailable }

    public static func title(for text: DocumentText) async throws -> String {
        let session = LanguageModelSession(
            instructions: """
                書類の文字を読み、買ったものが後から分かる件名を 1 行だけ答える。
                メーカー、製品名、型番、仕様、数量は残し、宣伝の言葉、金額、日付、宛名、店の名前は書かない。
                品目が複数あれば、主な 1 つの後に「ほか2点」のように書く。40 文字以内。説明や記号は付けない。
                """)
        // 内蔵モデルが一度に読める量に収める
        let excerpt = text.lines.joined(separator: "\n").prefix(1_500)
        let answer = try await session.respond(to: String(excerpt)).content
        let line = answer.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.trimmingCharacters(in: .whitespaces.union(["「", "」", "\"", "。"]))
    }
}
