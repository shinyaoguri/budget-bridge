import Foundation

/// 案件に入れる書類の名前
public enum DocumentName {
    /// 同じフォルダに入れられるよう、重なる名前には番号を付ける。順番は変えない
    ///
    /// `メモ.txt` は案件のメモとして読まれるので、書類には使わない。
    ///
    /// - Parameter existing: すでにフォルダにあるものの名前
    public static func unique(_ names: [String], besides existing: [String] = []) -> [String] {
        var taken = Set((existing + [Memo.fileName]).map(key))
        return names.map { name in
            var candidate = name
            var number = 2
            while !taken.insert(key(candidate)).inserted {
                candidate = numbered(name, number)
                number += 1
            }
            return candidate
        }
    }

    /// 種類が分かる名前。元の名前から分かるか、付けると長すぎるなら、そのままにする
    public static func adding(_ kind: DocumentKind?, to name: String) -> String {
        guard let kind, DocumentKind(in: name) == nil else { return name }
        let new = "\(kind.rawValue)_\(name)"
        return new.utf8.count <= maxLength ? new : name
    }

    /// ディスク上の名前の上限は 255 バイト。重なったときの番号の分を空けておく
    private static let maxLength = 250

    private static func numbered(_ name: String, _ number: Int) -> String {
        let suffix = (name as NSString).pathExtension
        guard !suffix.isEmpty else { return "\(name) \(number)" }
        return "\((name as NSString).deletingPathExtension) \(number).\(suffix)"
    }

    /// 多くのディスクは、大文字と小文字だけが違う名前や、文字の表し方だけが違う名前を同じとみなす
    private static func key(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }
}
