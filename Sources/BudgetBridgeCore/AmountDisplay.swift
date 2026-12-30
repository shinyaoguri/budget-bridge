import Foundation

/// 金額を画面に出すか、隠すか (docs/decisions/0253)
///
/// 金額を画面の文にする所は、ここだけに置く。渡さないと文を作れないので、新しい画面でも隠し忘れない。
public enum AmountDisplay: Hashable, Sendable {
    case shown, hidden

    /// 金額の代わりに出すもの。桁数が分からないように、いつも同じ長さにする
    public static let mask = "****"
    private static let yenMask = mask + "円"

    /// 単位を付けない円の金額。単位を別に置くときに使う
    public func number(_ yen: Int) -> String {
        self == .hidden ? Self.mask : yen.formatted(.number.grouping(.automatic))
    }

    /// 円の金額。カンマを付ける
    public func text(_ yen: Int, isApproximate: Bool = false) -> String {
        // 「約」も出さない。隠したものは、どれも同じに見せる
        self == .hidden ? Self.yenMask : (isApproximate ? "約" : "") + number(yen) + "円"
    }

    /// 足し算の内訳を残した金額
    public func text(_ amount: Amount) -> String {
        guard self == .shown else { return Self.yenMask }
        return (amount.isApproximate ? "約" : "") + amount.parts.map { text($0) }.joined(separator: " + ")
    }

    public func text(_ amount: ForeignAmount) -> String { self == .hidden ? Self.mask : amount.text }

    /// 金額だけを入れる欄の中身。書き方が違っていても、すべて隠す
    public func field(_ value: String) -> String {
        self == .hidden && !value.isEmpty ? Self.mask : value
    }

    /// 文の中の金額を隠す。フォルダの名前や、名前の入った知らせに使う
    ///
    /// 迷うものは隠す。`12800` のように単位の無い数は、名前の区切りに挟まれているか、項目の値の全体のときだけ隠す。
    public func hiding(in text: String) -> String {
        guard self == .hidden else { return text }
        let foreign = text.replacing(Self.foreign) { match in
            ForeignAmount(text: match.output) == nil ? String(match.output) : Self.mask
        }
        let masked = foreign.replacing(Self.run) { match in
            let run = match.output
            if run.contains(where: { "円¥￥".contains($0) }) { return Self.yenMask }
            if run.contains(where: { "万億$＄€£".contains($0) }) { return Self.mask }
            return Self.isBareAmount(run, in: foreign) ? Self.mask : String(run)
        }
        // 足し算の項の数も残さない
        return masked.replacing(Self.sum) { $0.output.contains("円") ? Self.yenMask : Self.mask }
    }

    /// `120USD`。通貨かどうかは `ForeignAmount` で決める
    nonisolated(unsafe) private static let foreign =
        /[0-9０-９][0-9０-９,，.．]* ?(?:[A-Za-zＡ-Ｚａ-ｚ]{3}|ドル|ユーロ|ポンド)/
    /// 金額かもしれない、数と記号の並び
    nonisolated(unsafe) private static let run =
        /約?(?:[¥￥$＄€£] ?)?[0-9０-９](?:[0-9０-９,，.．+＋約¥￥万億千]*(?: ?円)?)*/
    nonisolated(unsafe) private static let sum = /\*{4}円?(?: ?[+＋] ?\*{4}円?)+/

    /// 単位の無い数が、金額を書いたつもりのものに見えるか
    private static func isBareAmount(_ run: Substring, in text: String) -> Bool {
        let digits = NameText.canonical(run).filter(\.isDigit)
        guard digits.count >= 3 else { return false }
        if case .date = CalendarDate.read(NameText.canonical(run)) { return false }
        let before = text[..<run.startIndex].last { $0 != " " }
        let after = text[run.endIndex...].first
        return switch before {
        case "_", "＿": after.map { "_＿/」 \n".contains($0) } ?? true
        case "「": after == "」"
        case nil, "\n", ":", "：": after == nil || after == "\n"
        default: false
        }
    }
}
