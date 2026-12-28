import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// これまでの版で使っていたフォルダと設定を、今の版でもそのまま使えるか (docs/decisions/0098)。
///
/// 落ちたら、見本ではなくアプリを直す。
@MainActor @Suite final class CompatibilityTests {
    private let base: URL
    private let root: URL
    private let undoManager = UndoManager()

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        root = base.appending(path: "研究費")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func defaults() throws -> UserDefaults {
        TemporaryDefaults()
    }

    private func open(_ sample: FormatSample) async throws -> LedgerStore {
        try sample.write(to: root)
        let store = LedgerStore(
            root: root, defaults: try defaults(), trash: { try FileManager.default.removeItem(at: $0) })
        store.undoManager = undoManager
        await store.refresh()
        return store
    }

    /// 期待どおりの意味になるまで待つ
    private func expect(
        _ store: LedgerStore, toMean expected: FolderMeaning, _ what: String,
        comparing form: KeyPath<FolderMeaning, FolderMeaning> = \.self,
        sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while ContinuousClock.now < deadline {
            // 改名の途中は、メモの場所が変わっていて読めないことがある
            if let found = try? FolderMeaning(store),
                found[keyPath: form].sorted == expected[keyPath: form].sorted
            {
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        try #require(
            try FolderMeaning(store)[keyPath: form].sorted == expected[keyPath: form].sorted, "\(what)",
            sourceLocation: sourceLocation)
    }

    /// すべてのフォルダと、ファイルの中身
    private func disk() throws -> [String: Data?] {
        let paths = try FileManager.default.subpathsOfDirectory(atPath: root.path)
        return Dictionary(
            uniqueKeysWithValues: paths.map { path in
                let url = root.appending(path: path)
                return (path.precomposedStringWithCanonicalMapping, try? Data(contentsOf: url))
            })
    }

    /// 操作をすると変えたところだけが変わり、取り消すとすべて元に戻る
    private func check(
        _ name: String, _ what: String, comparing form: KeyPath<FolderMeaning, FolderMeaning> = \.self,
        _ operation: (LedgerStore, inout FolderMeaning) async throws -> Void
    ) async throws {
        let sample = try FormatSample(named: name)
        let store = try await open(sample)
        let before = try disk()
        var expected = sample.meaning
        try await operation(store, &expected)
        #expect(store.problem == nil)
        try await expect(store, toMean: expected.recounted, "\(what)の後", comparing: form)
        while undoManager.canUndo {
            undoManager.undo()
            await store.refresh()
        }
        try await expect(store, toMean: sample.meaning, "\(what)を取り消した後")
        #expect(store.problem == nil)
        #expect(try disk() == before)
    }

    /// 見本の予算に当たる、読み取った予算
    private func budget(_ budget: FolderMeaning.Budget, in store: LedgerStore) throws -> Budget {
        try #require(store.ledger?.budgets.first { $0.period == budget.period && $0.name == budget.name })
    }

    private func path(_ item: FolderMeaning.Case, in budget: Budget) throws -> FolderPath {
        try #require(
            budget.cases.first {
                $0.flow == item.flow && $0.stage.name == item.stage && $0.path.name == item.folder
            }
        ).path
    }

    @Test("これまでの形式の番号すべてに、見本がある")
    func hasSamples() {
        for number in 1...LedgerFormat.current {
            #expect(FormatSample.names.contains { $0.hasPrefix("format-\(number)/") })
        }
    }

    @Test("前の版と同じ意味に読む", arguments: FormatSample.names)
    func reads(name: String) async throws {
        let sample = try FormatSample(named: name)
        let store = try await open(sample)
        #expect(store.format == .supported)
        #expect(try FolderMeaning(store).sorted == sample.meaning.sorted)
    }

    @Test("すべての案件の内容を変えられる", arguments: FormatSample.names)
    func renamesCases(name: String) async throws {
        try await check(name, "案件の改名") { store, expected in
            for (index, budget) in expected.budgets.enumerated() {
                for (caseIndex, item) in budget.cases.enumerated() {
                    store.selectedCase = try self.path(item, in: self.budget(budget, in: store))
                    let title = "改名した件名\(caseIndex)"
                    store.updateEdit(try #require(store.edit).id) { $0.draft.title = title }
                    await store.save()
                    #expect(store.problem == nil)
                    expected.budgets[index].cases[caseIndex].title = title
                    expected.budgets[index].cases[caseIndex].folder =
                        expected.budgets[index].cases[caseIndex].standardFolder
                    try await self.expect(store, toMean: expected.recounted, item.folder)
                }
            }
        }
    }

    @Test("すべての案件を、次の段階か、ほかの段階へ移せる", arguments: FormatSample.names)
    func movesCases(name: String) async throws {
        try await check(name, "案件の移動") { store, expected in
            for (index, budget) in expected.budgets.enumerated() {
                for (caseIndex, item) in budget.cases.enumerated() {
                    let stages = budget.stages.filter { $0.flow == item.flow }
                    let next = stages.first { $0.name == item.stage }?.next.first
                    guard let stage = next ?? stages.first(where: { $0.name != item.stage })?.name
                    else { continue }
                    await store.move(
                        try self.path(item, in: self.budget(budget, in: store)),
                        to: StageName(name: stage))
                    #expect(store.problem == nil)
                    expected.budgets[index].cases[caseIndex].stage = stage
                    try await self.expect(store, toMean: expected.recounted, item.folder)
                }
            }
        }
    }

    @Test("どの予算にも案件を作れ、ひな形がメモに入る", arguments: FormatSample.names)
    func createsCases(name: String) async throws {
        let template = try FormatSample(named: name).files?["メモのひな形.txt"]
        try await check(name, "案件の作成") { store, expected in
            await store.readTemplate()
            for (index, budget) in expected.budgets.enumerated() {
                let found = try self.budget(budget, in: store)
                var new = NewCase(in: try #require(store.ledger), budget: found.path)
                new.draft.title = "新しい案件\(index)"
                new.draft.amount = "100円"
                let stage = try #require(found.stages.first { $0.path == new.stage })
                try await store.create(new)
                var item = FolderMeaning.Case(
                    flow: stage.flow, stage: stage.stage.name, folder: "", title: "新しい案件\(index)",
                    amount: "100円", labels: [], memo: template.map(FolderMeaning.Memo.init(text:)))
                item.folder = item.standardFolder
                expected.budgets[index].cases.append(item)
                try await self.expect(store, toMean: expected.recounted, budget.name)
            }
        }
    }

    @Test("予算を足せる", arguments: FormatSample.names)
    func createsBudget(name: String) async throws {
        try await check(name, "予算の作成") { store, expected in
            var new = NewBudget(in: try #require(store.ledger), today: .today)
            new.period = ""
            new.name = "新しい予算"
            new.amount = "10万円"
            new.stages = [NewStage(name: "検討中", deducts: false), NewStage(name: "発注済")]
            try await store.create(new)
            expected.budgets.append(
                FolderMeaning.Budget(
                    name: "新しい予算", amount: "100000円",
                    stages: [
                        FolderMeaning.Stage(name: "検討中", deducts: false, next: ["発注済"]),
                        FolderMeaning.Stage(name: "発注済", deducts: true, next: []),
                    ],
                    cases: []))
        }
    }

    @Test("どの予算も、名前と金額と段階を変えられる", arguments: FormatSample.names)
    func editsBudgets(name: String) async throws {
        try await check(name, "予算の変更", comparing: \.withExcludedNames) { store, expected in
            for index in expected.budgets.indices {
                var budget = expected.budgets[index]
                var edit = BudgetEdit(try self.budget(budget, in: store))
                budget.name += " 改"
                edit.name = budget.name
                if budget.amount != nil {
                    budget.amount = "990000円"
                    edit.amount = "99万円"
                }
                // どの流れも、始めの段階の名前を変え、終わりに段階を足す
                for flow in edit.flows.indices {
                    let flowName = edit.flows[flow].name
                    let old = edit.flows[flow].stages[0].name
                    edit.flows[flow].stages[0].name = "変えた段階"
                    edit.flows[flow].stages.append(NewStage(name: "足した段階"))
                    var stages = budget.stages.filter { $0.flow == flowName }
                    stages[0].name = "変えた段階"
                    stages[stages.count - 1].next = ["足した段階"]
                    stages.append(
                        FolderMeaning.Stage(flow: flowName, name: "足した段階", deducts: true, next: []))
                    budget.stages = budget.stages.filter { $0.flow != flowName } + stages
                    for item in budget.cases.indices
                    where budget.cases[item].flow == flowName && budget.cases[item].stage == old {
                        budget.cases[item].stage = "変えた段階"
                    }
                }
                try await store.save(edit)
                expected.budgets[index] = budget
                try await self.expect(
                    store, toMean: expected.recounted, budget.name, comparing: \.withExcludedNames)
            }
        }
    }

    @Test("どの段階も、残額に入れるかを変えられる", arguments: FormatSample.names)
    func togglesStages(name: String) async throws {
        try await check(name, "残額に入れるかの変更", comparing: \.withExcludedNames) { store, expected in
            for (index, budget) in expected.budgets.enumerated() {
                for stage in Set(budget.stages.map(\.name)).sorted() {
                    var edit = BudgetEdit(try self.budget(budget, in: store))
                    for flow in edit.flows.indices {
                        for index in edit.flows[flow].stages.indices
                        where edit.flows[flow].stages[index].name == stage {
                            edit.flows[flow].stages[index].deducts.toggle()
                        }
                    }
                    try await store.save(edit)
                    for item in budget.stages.indices where budget.stages[item].name == stage {
                        expected.budgets[index].stages[item].deducts.toggle()
                    }
                    try await self.expect(
                        store, toMean: expected.recounted, stage, comparing: \.withExcludedNames)
                }
            }
        }
    }

    @Test("案件を対象外にでき、対象外のフォルダを対象に戻せる", arguments: FormatSample.names)
    func excludes(name: String) async throws {
        try await check(name, "対象外の変更") { store, expected in
            for folder in expected.excluded where folder.split(separator: "/").count <= 2 {
                await store.setExcluded(false, FolderPath(folder.split(separator: "/").map(String.init)))
                expected.excluded.removeAll { $0 == folder }
                try await self.expect(store, toMean: expected, folder)
            }
            for (index, budget) in expected.budgets.enumerated() {
                let item = try #require(budget.cases.first)
                let path = try self.path(item, in: self.budget(budget, in: store))
                await store.setExcluded(true, path)
                expected.budgets[index].cases.removeFirst()
                let name = "_" + item.folder
                expected.excluded.append((path.components.dropLast() + [name]).joined(separator: "/"))
                try await self.expect(store, toMean: expected.recounted, item.folder)
            }
        }
    }

    @Test("まとまりの名前を変えられる", arguments: FormatSample.names)
    func renamesPeriods(name: String) async throws {
        try await check(name, "まとまりの改名") { store, expected in
            for period in Set(expected.budgets.compactMap(\.period)) {
                var rename = try #require(PeriodRename(FolderPath([period])))
                rename.name = "改名したまとまり"
                try await store.save(rename)
                for index in expected.budgets.indices where expected.budgets[index].period == period {
                    expected.budgets[index].period = rename.name
                }
                expected.excluded = expected.excluded.map {
                    $0.hasPrefix(period + "/") ? rename.name + $0.dropFirst(period.count) : $0
                }
            }
        }
    }

    @Test("どのメモも、直したところだけを変えて保存できる", arguments: FormatSample.names)
    func savesMemos(name: String) async throws {
        let sample = try FormatSample(named: name)
        let store = try await open(sample)
        var expected = sample.meaning
        for (index, budget) in expected.budgets.enumerated() {
            for (caseIndex, item) in budget.cases.enumerated() {
                let path = try path(item, in: self.budget(budget, in: store))
                let file = try #require(store.urls[path]).appending(path: Memo.fileName)
                // `String(contentsOf:)` は、先頭の BOM を落とすことがある
                let old = String(decoding: (try? Data(contentsOf: file)) ?? Data(), as: UTF8.self)
                store.selectedCase = path
                await store.readMemo()
                var memo = item.memo ?? FolderMeaning.Memo(items: [], body: "")
                var text = old
                store.updateEdit(try #require(store.edit).id) {
                    let line = $0.memo.edit?.draft.lines.firstIndex { $0.name != nil }
                    if let line { $0.memo.edit?.draft.setValue("変えた値", at: line) }
                    if !memo.body.isEmpty || line == nil { $0.memo.edit?.draft.body += "書き足した文" }
                }
                if let value = memo.items.first?[1] {
                    let range = try #require(text.range(of: value))
                    text.replaceSubrange(range, with: "変えた値")
                    memo.items[0][1] = "変えた値"
                }
                if !memo.body.isEmpty || memo.items.isEmpty {
                    text += "書き足した文"
                    memo.body += "書き足した文"
                }
                await store.saveMemo()
                #expect(store.problem == nil)
                #expect(try Data(contentsOf: file) == Data(text.utf8), "\(item.folder)")
                expected.budgets[index].cases[caseIndex].memo = memo
            }
        }
        try await expect(store, toMean: expected, "メモの保存の後")
    }

    @Test("前の版が覚えた、選んだフォルダと畳み方を引き継ぐ")
    func settings() async throws {
        try FormatSample(named: "format-1/procedure.json").write(to: root)
        let store = OpenedRoot(defaults: try defaults(savedAs: "settings/1.json")).store
        #expect(store.root?.path == root.path)
        #expect(store.preferences.collapsedPeriods == [FolderPath(["2026年度"])])
        #expect(
            store.preferences.foldedColumns == [StageName(name: "完了"), StageName(name: "見送り")])
        await store.refresh()
        #expect(store.ledger?.budgets.count == 1)
    }

    @Test("前の版が覚えた、予算の順番を引き継ぐ")
    func budgetOrder() throws {
        let store = OpenedRoot(defaults: try defaults(savedAs: "settings/2.json")).store
        #expect(store.preferences.collapsedPeriods == [FolderPath(["2025年度"])])
        #expect(
            store.preferences.budgetOrder.paths == [
                FolderPath(["2026年度", "学内_10万円"]), FolderPath(["2026年度", "科研費A_10万円"]),
            ])
    }

    @Test("前の版が覚えた、予算の色を引き継ぐ")
    func budgetColors() throws {
        let store = OpenedRoot(defaults: try defaults(savedAs: "settings/3.json")).store
        #expect(
            store.preferences.budgetColors
                == BudgetColors([
                    FolderPath(["2026年度", "科研費A_10万円"]): BudgetColor(red: 44, green: 142, blue: 254),
                    FolderPath(["学内_10万円"]): BudgetColor(red: 10, green: 11, blue: 12),
                ]))
    }

    /// 見本の設定を、このテストのルートのものとして入れる
    private func defaults(savedAs sample: String) throws -> UserDefaults {
        let text = try String(contentsOf: FormatSample.directory.appending(path: sample), encoding: .utf8)
            .replacingOccurrences(of: "{root}", with: root.path)
        let saved = try #require(
            try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        let defaults = try defaults()
        for (key, value) in saved { defaults.set(value, forKey: key) }
        return defaults
    }

    @Test("設定の置き場所を決めるアプリの ID を変えない")
    func bundleIdentifier() throws {
        let file = FormatSample.directory.appending(path: "../../Resources/Info.plist").standardized
        let info = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
        #expect(
            (info as? [String: Any])?["CFBundleIdentifier"] as? String == "com.shinyaoguri.BudgetBridge")
    }
}
