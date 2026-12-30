extension Stage {
    /// 送り仮名・空白・大文字と小文字のほかは同じ名前か。同じ段階を書き間違えたのかもしれない。
    ///
    /// `発注済` と `発注済み`、`支払い済` と `支払済み` が当てはまる。`発注` と `発注済` や、`確認した` と `確認する` は、
    /// わざと分けていることがあるので当てはまらない (docs/decisions/0209)。まったく同じ名前も含まない
    func isSimilar(to other: Stage) -> Bool {
        guard name != other.name else { return false }
        let (mine, theirs) = (NameSkeleton(name), NameSkeleton(other.name))
        return mine.letters == theirs.letters
            && zip(mine.kana, theirs.kana).allSatisfy { $0 == $1 || $0.isEmpty || $1.isEmpty }
    }
}

/// 名前を、ひらがなと、そのほかの文字に分けたもの
private struct NameSkeleton {
    /// ひらがなのほかの文字
    private(set) var letters: [Character] = []
    /// `letters` の前・間・後ろにあるひらがな。`letters` より 1 つ多い
    private(set) var kana = [""]

    init(_ name: String) {
        for character in NewBudget.key(of: name) where !character.isWhitespace {
            if Self.hiragana.contains(character) {
                kana[kana.count - 1].append(character)
            } else {
                letters.append(character)
                kana.append("")
            }
        }
        // ひらがなだけの名前では、ひらがなが送り仮名ではない
        if letters.isEmpty {
            letters = Array(kana[0])
            kana = []
        }
    }

    private static let hiragana: ClosedRange<Character> = "ぁ"..."ゖ"
}
