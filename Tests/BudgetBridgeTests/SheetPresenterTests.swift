import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// シートと選択画面を、いつ、何から始めて開くか
@MainActor @Suite struct SheetPresenterTests {
    private static let budget = FolderPath(["科研費A_1000円"])
    private static let bulb = FolderPath(budget.components + ["20_発注済", "電球_300円"])
    private static let tool = FolderPath(budget.components + ["20_発注済", "工具_200円"])
    private static let tree = FolderNode.folder(
        "研究費",
        [
            .folder(
                "科研費A_1000円",
                [
                    .folder("10_検討中"), .folder("20_発注済", [.folder("電球_300円"), .folder("工具_200円")]),
                ])
        ])

    private func store(_ tree: FolderNode = tree) async -> LedgerStore {
        let store = LedgerStore(
            root: URL(filePath: "/ダミー/研究費"), defaults: TemporaryDefaults(),
            scan: { _, _ in FolderScan(ledger: Ledger.read(root: tree), urls: [:]) })
        await store.refresh()
        return store
    }

    private func presenter(_ store: LedgerStore) -> SheetPresenter { SheetPresenter { store } }

    /// 開き方のすべて
    enum Opening: CaseIterable {
        case createCase, importDocuments, createBudget, edit, rename, report, chooseRoot, chooseDocuments
        case addDocuments, delete, deleteCase, merge, overlap, color
    }

    private func open(_ opening: Opening, _ sheets: SheetPresenter, _ store: LedgerStore) throws {
        let budget = try #require(store.ledger?.budgets.first)
        switch opening {
        case .createCase: sheets.createCase()
        case .importDocuments: sheets.importDocuments([URL(filePath: "/ダミー/a.pdf")])
        case .createBudget: sheets.createBudget()
        case .edit: sheets.edit(budget)
        case .color: sheets.chooseColor(of: budget)
        case .rename: sheets.rename(try #require(PeriodRename(FolderPath(["2026年度"]))))
        case .report: sheets.reportProblem()
        case .chooseRoot: sheets.open(.root)
        case .chooseDocuments: sheets.open(.documents)
        case .addDocuments: sheets.open(.addedDocuments)
        case .delete: sheets.confirmDeletion(of: budget)
        case .deleteCase: sheets.confirmDeletion(of: try card(SheetPresenterTests.bulb, in: store))
        case .overlap:
            _ = sheets.drop([SheetPresenterTests.tool], on: try card(SheetPresenterTests.bulb, in: store))
        case .merge: sheets.merge(try #require(store.ledger?.cards.first))
        }
    }

    private func card(_ path: FolderPath, in store: LedgerStore) throws -> LocatedCase {
        try #require(store.ledger?.cards.first { $0.id == path })
    }

    @Test("カードに重ねたのが 1 件なら確かめ、自分の上なら何もしない。いくつかなら、列へ移すことに任せる")
    func dropOnCard() async throws {
        let store = await store()
        let sheets = presenter(store)
        let bulb = try card(Self.bulb, in: store)
        #expect(!sheets.drop([Self.tool, Self.bulb], on: bulb))
        #expect(sheets.drop([Self.bulb], on: bulb))
        #expect(sheets.overlap == nil)
        #expect(sheets.drop([Self.tool], on: bulb))
        #expect(sheets.overlap?.source.id == Self.tool)
        #expect(sheets.overlap?.target.id == Self.bulb)
    }

    /// 開いているものを表す文。何も開いていなければ空
    private func state(_ sheets: SheetPresenter) -> [String] {
        [
            sheets.sheet.map { "\($0.id)" }, sheets.filePicker.map { "\($0)" },
            sheets.budgetToDelete.map { "\($0.path)" }, sheets.caseToDelete.map { "\($0.id)" },
            sheets.overlap.map { "\($0.source.id)" },
        ].compactMap(\.self)
    }

    @Test("どれかを開いている間は、ほかを頼まれても開かない。閉じると開ける", arguments: Opening.allCases)
    func oneAtATime(first: Opening) async throws {
        let store = await store()
        let sheets = presenter(store)
        #expect(sheets.canOpen)
        try open(first, sheets, store)
        let opened = state(sheets)
        #expect(opened.count == 1)
        #expect(!sheets.canOpen)
        #expect(!sheets.canCreateCase)
        #expect(!sheets.canCreateBudget)
        for other in Opening.allCases {
            try open(other, sheets, store)
            #expect(state(sheets) == opened)
        }
        sheets.sheet = nil
        if let picker = sheets.filePicker { sheets.close(picker) }
        sheets.closeDeletion()
        sheets.closeOverlap()
        #expect(state(sheets).isEmpty)
        #expect(sheets.canOpen)
    }

    @Test("入力を捨てるかを確かめている間は、何も開かない", arguments: Opening.allCases)
    func whileHolding(opening: Opening) async throws {
        let store = await store()
        let sheets = presenter(store)
        #expect(sheets.canCreateCase)
        store.budgetSelection = .budget(Self.budget)
        store.selectedCase = Self.bulb
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "机" }
        store.selectedCase = Self.tool
        #expect(store.heldSelection != nil)
        #expect(!sheets.canEditSelectedBudget)
        try open(opening, sheets, store)
        #expect(state(sheets).isEmpty)
    }

    @Test("予算が無ければ、案件は作れないが、予算は作れる")
    func withoutBudgets() async throws {
        let sheets = presenter(await store(.folder("研究費")))
        #expect(!sheets.canCreateCase)
        #expect(!sheets.canEditSelectedBudget)
        sheets.createCase()
        #expect(sheets.sheet == nil)
        #expect(sheets.canCreateBudget)
    }

    @Test("フォルダを選んでいなくても、フォルダの選択と報告は開ける")
    func withoutRoot() {
        let sheets = presenter(LedgerStore(root: nil, defaults: TemporaryDefaults()))
        #expect(!sheets.canCreateBudget)
        sheets.createBudget()
        #expect(sheets.sheet == nil)
        sheets.open(.root)
        #expect(sheets.isChoosing(.root).wrappedValue)
        sheets.isChoosing(.root).wrappedValue = false
        sheets.reportProblem()
        #expect(sheets.sheet != nil)
    }

    @Test("案件は、指した予算と段階から始め、指さなければ、左で選んでいる予算から始める")
    func newCase() async throws {
        let store = await store()
        let sheets = presenter(store)
        sheets.createCase(in: Self.budget, column: StageName(name: "発注済"))
        guard case .newCase(let entry) = sheets.sheet else {
            Issue.record("案件のシートではない")
            return
        }
        #expect(entry.new.budget == Self.budget)
        #expect(entry.new.stage == Self.bulb.parent)
        #expect(entry.documents == nil)

        sheets.sheet = nil
        store.budgetSelection = .budget(Self.budget)
        sheets.importDocuments([URL(filePath: "/ダミー/a.pdf")])
        guard case .newCase(let entry) = sheets.sheet else {
            Issue.record("案件のシートではない")
            return
        }
        #expect(entry.new.budget == Self.budget)
        #expect(entry.documents?.entries.count == 1)
    }

    @Test("閉じたと知らされた選択画面が、開いているものと違えば、そのままにする")
    func closesOnlyItsOwn() {
        let sheets = presenter(LedgerStore(root: nil, defaults: TemporaryDefaults()))
        sheets.open(.root)
        sheets.close(.documents)
        #expect(sheets.filePicker == .root)
    }
}
