import BudgetBridgeCore
import BudgetBridgeDocuments
import Foundation

/// 書類 1 つを読んだ結果と、取引の名前から分かる正解の比べ方。
///
/// 共有してよいのは件数と割合だけなので、名前や金額をここより先へ渡さない。
struct Measured: Sendable {
    enum Outcome: Sendable {
        /// いちばん確からしいものが正解
        case first
        /// 候補の 5 番目までに正解がある
        case candidate
        case wrong
        case notFound
    }

    enum Source: String, CaseIterable, Sendable {
        case embedded = "文字の入った PDF"
        case recognized = "画像の PDF (文字認識)"
        case photo = "写真"
        case unreadable = "開けないか、書類ではなさそうなもの"

        init(_ source: DocumentText.Source) {
            self =
                switch source {
                case .embedded: .embedded
                case .recognized: .recognized
                case .photo: .photo
                }
        }
    }

    /// どの取引の書類か。まとめるためだけに使う
    let item: Int
    let source: Source
    /// 名前に正解が無ければ `nil`
    var amount: Outcome?
    var date: Outcome?
    /// ファイル名に種類が書いてあるときだけ比べる
    var isKindRight: Bool?
    /// 取引の件名と、モデルの案の似ている度合い。0〜1
    var titleSimilarity: Double?
    var didTitleFail = false
    var readSeconds = 0.0
    var titleSeconds: Double?
}

extension Measured.Outcome {
    init<Value: Equatable>(_ candidates: [Value], answer: Value) {
        if candidates.isEmpty {
            self = .notFound
        } else if candidates[0] == answer {
            self = .first
        } else {
            self = candidates.prefix(5).contains(answer) ? .candidate : .wrong
        }
    }

    /// 取引の中のどれか 1 つの書類で分かればよいので、いちばん良いものを採る
    fileprivate var rank: Int {
        switch self {
        case .first: 0
        case .candidate: 1
        case .wrong: 2
        case .notFound: 3
        }
    }
}

/// 取引 1 つの書類をまとめて読んだとき、アプリが入力欄に入れる値の当たり外れ
///
/// いちばん確からしい候補ではなく、`DocumentProposal` が選んだものを比べる。決めきれずに空にすることもある。
struct MeasuredCase: Sendable {
    enum Filling: Equatable, Sendable {
        case right
        /// 違う値が入る。`isListed` は、候補から正解を選び直せるか
        case wrong(isListed: Bool)
        case blank(isListed: Bool)
    }

    /// 名前に正解が無ければ `nil`
    var amount: Filling?
    var date: Filling?
}

extension MeasuredCase {
    init(_ proposal: DocumentProposal, answer: CaseName) {
        // `約` の付いた金額は、まだ正解とは言えない
        if let amount = answer.amount, !amount.isApproximate {
            self.amount = Filling(
                proposal.amount?.yen, choices: proposal.amounts.map(\.yen), answer: amount.yen)
        }
        if let date = answer.date {
            self.date = Filling(proposal.date, choices: proposal.dates.map(\.date), answer: date)
        }
    }
}

extension MeasuredCase.Filling {
    init<Value: Equatable>(_ filled: Value?, choices: [Value], answer: Value) {
        if filled == answer {
            self = .right
        } else {
            let isListed = choices.contains(answer)
            self = filled == nil ? .blank(isListed: isListed) : .wrong(isListed: isListed)
        }
    }
}

struct Report {
    let results: [Measured]
    let cases: [MeasuredCase]
    let isModelAvailable: Bool

    var text: String {
        var lines = ["書類 \(results.count) 件 (取引 \(Set(results.map(\.item)).count) 件)"]
        for source in Measured.Source.allCases {
            let part = results.filter { $0.source == source }
            guard !part.isEmpty else { continue }
            lines.append("")
            lines.append("■ \(source.rawValue): \(part.count) 件")
            guard source != .unreadable else { continue }
            lines.append("  金額: " + Self.summary(part.compactMap(\.amount)))
            lines.append("  日付: " + Self.summary(part.compactMap(\.date)))
            lines.append("  読み取り: 平均 \(Self.seconds(part.map(\.readSeconds)))")
        }
        lines.append("")
        lines.append("■ 取引ごと (どれか 1 つの書類で分かればよいとしたとき)")
        lines.append("  金額: " + Self.summary(best(\.amount)))
        lines.append("  日付: " + Self.summary(best(\.date)))
        lines.append("")
        lines.append("■ アプリが入力欄に入れる値 (取引の書類をまとめて読んだとき)")
        lines.append("  金額: " + Self.summary(cases.compactMap(\.amount)))
        lines.append("  日付: " + Self.summary(cases.compactMap(\.date)))
        lines.append("")
        let kinds = results.compactMap(\.isKindRight)
        lines.append("■ 書類の種類 (ファイル名に種類があるもの): " + Self.rate(kinds.count { $0 }, of: kinds.count))
        lines.append("")
        lines.append("■ 件名 (内蔵モデル): " + titles)
        return lines.joined(separator: "\n")
    }

    private var titles: String {
        guard isModelAvailable else { return "この Mac では使えません" }
        let similarities = results.compactMap(\.titleSimilarity).sorted()
        let failed = results.count { $0.didTitleFail }
        guard !similarities.isEmpty else { return "作れたもの 0 件、作れなかったもの \(failed) 件" }
        let mean = similarities.reduce(0, +) / Double(similarities.count)
        return "作れたもの \(similarities.count) 件、作れなかったもの \(failed) 件、"
            + "似ている度合い 平均 \(Self.percent(mean)) 中央 \(Self.percent(similarities[similarities.count / 2]))、"
            + "平均 \(Self.seconds(results.compactMap(\.titleSeconds)))"
    }

    private func best(_ outcome: KeyPath<Measured, Measured.Outcome?>) -> [Measured.Outcome] {
        Dictionary(grouping: results, by: \.item).values
            .compactMap { $0.compactMap { $0[keyPath: outcome] }.min { $0.rank < $1.rank } }
    }

    private static func summary(_ outcomes: [Measured.Outcome]) -> String {
        func count(_ wanted: Measured.Outcome) -> Int { outcomes.count { $0 == wanted } }
        return "正解 \(rate(count(.first), of: outcomes.count))、候補の中に正解 \(count(.candidate)) 件、"
            + "違うもの \(count(.wrong)) 件、見つからない \(count(.notFound)) 件"
    }

    private static func summary(_ fillings: [MeasuredCase.Filling]) -> String {
        func count(_ wanted: MeasuredCase.Filling...) -> Int { fillings.count { wanted.contains($0) } }
        return "正しく入る \(rate(count(.right), of: fillings.count))、"
            + "違う値が入る \(count(.wrong(isListed: true), .wrong(isListed: false))) 件、"
            + "空のまま \(count(.blank(isListed: true), .blank(isListed: false))) 件、"
            + "候補から選び直せる \(count(.wrong(isListed: true), .blank(isListed: true))) 件"
    }

    private static func rate(_ count: Int, of total: Int) -> String {
        total == 0 ? "比べられるものなし" : "\(count)/\(total) 件 (\(percent(Double(count) / Double(total))))"
    }

    private static func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

    private static func seconds(_ values: [Double]) -> String {
        guard !values.isEmpty else { return "-" }
        let mean = values.reduce(0, +) / Double(values.count)
        return "\((mean * 10).rounded() / 10) 秒"
    }
}

/// 2 文字ずつの重なりで比べる。語順や言い回しが少し違っても、同じ製品名なら高くなる
func similarity(_ lhs: String, _ rhs: String) -> Double {
    func pairs(_ text: String) -> Set<String> {
        let letters = text.precomposedStringWithCompatibilityMapping.lowercased()
            .filter { $0.isLetter || $0.isNumber }
        guard letters.count > 1 else { return Set(letters.map(String.init)) }
        return Set(zip(letters, letters.dropFirst()).map { "\($0)\($1)" })
    }
    let (lhs, rhs) = (pairs(lhs), pairs(rhs))
    guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
    return 2 * Double(lhs.intersection(rhs).count) / Double(lhs.count + rhs.count)
}
