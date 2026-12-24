/// 管理の対象にしないという印。フォルダと書類の名前の先頭の `_` で表す (docs/decisions/0093)。
///
/// 印は対象そのものの名前にあるので、上のフォルダを改名しても、動かしても外れない。
public enum ExclusionMark {
    public static func isMarked(_ name: String) -> Bool { name.first.map(marks.contains) == true }

    static func marking(_ name: String) -> String { "_" + name }

    /// 印を外した名前。名前が無くなるか、隠しフォルダになるなら `nil`
    static func unmarking(_ name: String) -> String? {
        let rest = String(name.drop(while: marks.contains))
        return rest.allSatisfy(\.isWhitespace) || rest.hasPrefix(".") ? nil : rest
    }

    /// 全角も同じとみなす
    private static let marks: Set<Character> = ["_", "＿"]
}

extension FolderPath {
    /// 対象外にするか、対象に戻した後の位置。変わらないか、変えられなければ `nil`
    public func marked(asExcluded isExcluded: Bool) -> FolderPath? {
        guard let name, ExclusionMark.isMarked(name) != isExcluded,
            let new = isExcluded ? ExclusionMark.marking(name) : ExclusionMark.unmarking(name)
        else { return nil }
        return parent.appending(new)
    }
}
