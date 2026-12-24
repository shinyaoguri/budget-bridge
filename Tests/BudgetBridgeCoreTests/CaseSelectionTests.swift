import Testing

@testable import BudgetBridgeCore

@Suite struct CaseSelectionTests {
    private static let column = ["a", "b", "c", "d"].map { FolderPath(["10_検討中", $0]) }
    private static let other = FolderPath(["20_発注済", "x"])

    private func names(_ selection: CaseSelection) -> [String] { selection.items.compactMap(\.name).sorted() }

    @Test("1 件ずつ加え、もう一度で外す")
    func toggle() {
        var selection = CaseSelection()
        selection.toggle(Self.column[0])
        selection.toggle(Self.column[2])
        #expect(names(selection) == ["a", "c"])
        selection.toggle(Self.column[0])
        #expect(names(selection) == ["c"])
    }

    @Test("詳細を開いている案件は、選び始めるときだけ加える")
    func startsWithOpened() {
        var selection = CaseSelection()
        selection.toggle(Self.column[1], opened: Self.column[0])
        #expect(names(selection) == ["a", "b"])
        selection.toggle(Self.column[0], opened: Self.column[0])
        selection.toggle(Self.column[2], opened: Self.column[0])
        #expect(names(selection) == ["b", "c"])

        selection.clear()
        selection.toggle(Self.column[0], opened: Self.column[0])
        #expect(names(selection) == ["a"])
    }

    @Test("範囲は上へも下へも選べ、続けて伸ばすと同じ端から測る")
    func extend() {
        var selection = CaseSelection()
        selection.toggle(Self.column[2])
        selection.extend(to: Self.column[3], in: Self.column)
        selection.extend(to: Self.column[1], in: Self.column)
        #expect(names(selection) == ["b", "c", "d"])
    }

    @Test("別の列を押したら、間を埋めずにそれだけを加える")
    func extendAcrossColumns() {
        var selection = CaseSelection()
        selection.toggle(Self.other)
        selection.extend(to: Self.column[2], in: Self.column)
        #expect(names(selection) == ["c", "x"])
        // 次の範囲は、新しい列から測る
        selection.extend(to: Self.column[0], in: Self.column)
        #expect(names(selection) == ["a", "b", "c", "x"])
    }

    @Test("詳細を開いている案件から、範囲を始められる")
    func extendFromOpened() {
        var selection = CaseSelection()
        selection.extend(to: Self.column[2], in: Self.column, opened: Self.column[0])
        #expect(names(selection) == ["a", "b", "c"])
    }

    @Test("改名を追い、見つからないものを外す")
    func follow() {
        let ledger = Ledger.read(
            root: .folder("科研費A_10万円", [.folder("10_検討中", [.folder("a2"), .folder("b")]), .folder("80_完了")]))
        var selection = CaseSelection()
        selection.add([Self.column[0], Self.column[1], Self.column[3]])
        selection.follow(
            [FolderRename(from: Self.column[0], to: FolderPath(["10_検討中", "a2"]))], in: ledger.cards)
        #expect(names(selection) == ["a2", "b"])
    }
}
