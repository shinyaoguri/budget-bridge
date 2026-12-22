import Testing

@testable import BudgetBridgeCore

@Suite struct ExclusionListTests {
    private static let catalogs = FolderPath(["2026年度", "カタログ集"])
    private static let photos = FolderPath(["写真"])

    private func added(_ path: FolderPath, to text: String) -> String {
        var list = ExclusionList(text: text)
        let isAdded = list.add(path)
        #expect(isAdded)
        return list.text
    }

    @Test("見出しの次の行から空行までを読み、ほかの文章は読まない")
    func read() {
        let list = ExclusionList(
            text: "番号の意味\n10 > 検討中\n\n■ 管理の対象にしないフォルダ\n2026年度 > カタログ集\n- 写真\n2026年度＞カタログ集\n\n連絡先\n")
        #expect(list.paths == [Self.catalogs, Self.photos])
    }

    @Test("見出しが無いか、文の途中に出てくるだけなら、何も読まない", arguments: ["", "写真\n", "管理の対象にしないフォルダは次のとおり\n写真\n"])
    func noHeading(text: String) {
        #expect(ExclusionList(text: text).paths.isEmpty)
    }

    @Test(
        "一覧の最後に足し、ほかの文字と改行は変えない",
        arguments: [
            ("前\r\n管理の対象にしないフォルダ\r\n写真\r\n\r\n後", "前\r\n管理の対象にしないフォルダ\r\n写真\r\n2026年度 > カタログ集\r\n\r\n後"),
            ("管理の対象にしないフォルダ", "管理の対象にしないフォルダ\n2026年度 > カタログ集\n"),
            ("管理の対象にしないフォルダ\n\n後", "管理の対象にしないフォルダ\n2026年度 > カタログ集\n\n後"),
            ("説明", "説明\n\n管理の対象にしないフォルダ\n2026年度 > カタログ集\n"),
            ("説明\n\n", "説明\n\n管理の対象にしないフォルダ\n2026年度 > カタログ集\n"),
        ])
    func add(text: String, expected: String) {
        #expect(Array(added(Self.catalogs, to: text).utf8) == Array(expected.utf8))
        #expect(ExclusionList(text: expected).paths.contains(Self.catalogs))
    }

    @Test("足してから外すと元に戻り、もう書いてあるものは足さない")
    func remove() {
        let text = "管理の対象にしないフォルダ\n写真\n\n写真\n"
        #expect(added(Self.photos, to: text) == text)
        var list = ExclusionList(text: added(Self.catalogs, to: text))
        list.remove(Self.catalogs)
        #expect(list.text == text)
        list.remove(Self.photos)
        // 一覧の外にある同じ文字は消さない
        #expect(list.text == "管理の対象にしないフォルダ\n\n写真\n")
    }

    @Test("空のファイルには説明を付けて書き、読み直せる")
    func addToEmpty() {
        let text = added(Self.photos, to: "")
        #expect(ExclusionList(text: text).paths == [Self.photos])
        #expect(text.hasSuffix("\n\n管理の対象にしないフォルダ\n写真\n"))
    }

    @Test("読み直すと別の場所になる名前は書かない", arguments: ["a > b", "a>b", "- 写真", "a\nb", "管理の対象にしないフォルダ", " 写真"])
    func refused(name: String) {
        var list = ExclusionList(text: "説明\n")
        let isAdded = list.add(FolderPath([name]))
        #expect(!isAdded)
        #expect(list.text == "説明\n")
    }
}
