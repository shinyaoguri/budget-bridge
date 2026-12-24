import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 本物のフォルダを一時的に作って、いくつかにまたがる変更と、途中で失敗したときの巻き戻しを試す
@Suite final class FolderStepsTests {
    private let root: URL
    private var budget: URL { root.appending(path: "科研費A_10万円") }
    private static let rules = "検討中: 引かない\r\n\r\n控え"
    private static let exclusions = "管理の対象にしないフォルダ\n科研費A_10万円 > 10_検討中 > 写真\n"

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["10_検討中/写真", "10_検討中/机_3000円", "20_発注済"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
        try Data(Self.rules.utf8).write(to: budget.appending(path: "残額の計算.txt"))
        try Data(Self.exclusions.utf8).write(to: root.appending(path: ExclusionList.fileName))
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    /// 中のフォルダとファイルのすべて。ファイルは中身も含む
    private func snapshot() throws -> [String: Data] {
        let paths = try FileManager.default.subpathsOfDirectory(atPath: root.path)
        return Dictionary(
            uniqueKeysWithValues: paths.map {
                (
                    $0.precomposedStringWithCanonicalMapping,
                    (try? Data(contentsOf: root.appending(path: $0))) ?? Data()
                )
            })
    }

    private var steps: [FolderStep] {
        let stage = FolderRename(
            from: FolderPath(["科研費A_10万円", "10_検討中"]), to: FolderPath(["科研費A_10万円", "10_相談中"]))
        let whole = FolderRename(from: FolderPath(["科研費A_10万円"]), to: FolderPath(["基盤_20万円"]))
        return [
            .rename(budget.appending(path: "10_検討中"), to: budget.appending(path: "10_相談中")),
            .renameStages(in: budget, [StageRename(from: "検討中", to: "相談中")]),
            .renameExclusions(in: root, [stage, whole]),
            .rename(budget, to: root.appending(path: "基盤_20万円")),
        ]
    }

    @Test("フォルダと 2 つのファイルをまとめて変え、逆の順に行うと完全に元へ戻る")
    func performAndReverse() throws {
        let before = try snapshot()
        try FolderWriter.perform(steps)
        let after = try snapshot()
        #expect(after["基盤_20万円/10_相談中/机_3000円"] != nil)
        #expect(after["基盤_20万円/残額の計算.txt"] == Data("相談中: 引かない\r\n\r\n控え".utf8))
        #expect(
            after[ExclusionList.fileName] == Data("管理の対象にしないフォルダ\n基盤_20万円 > 10_相談中 > 写真\n".utf8))
        #expect(after.keys.allSatisfy { !$0.contains("科研費A") && !$0.contains("検討中") })

        try FolderWriter.perform(steps.reversed().map(\.reversed))
        #expect(try snapshot() == before)
    }

    @Test("最後の改名の先に同じ名前があれば、済んだ分もすべて元に戻す")
    func rollback() throws {
        try FileManager.default.createDirectory(
            at: root.appending(path: "基盤_20万円/資料"), withIntermediateDirectories: true)
        let before = try snapshot()
        #expect(throws: FolderWriteError.nameTaken) { try FolderWriter.perform(self.steps) }
        #expect(try snapshot() == before)
    }

    @Test("ファイルを書き換えられなければ、フォルダの名前も元に戻す", arguments: [true, false])
    func unreadableFile(isRules: Bool) throws {
        let file =
            isRules ? budget.appending(path: "残額の計算.txt") : root.appending(path: ExclusionList.fileName)
        try #require("検討中: 引かない\n".data(using: .shiftJIS)).write(to: file)
        let before = try snapshot()
        #expect(throws: FolderWriteError.self) { try FolderWriter.perform(self.steps) }
        #expect(try snapshot() == before)
    }

    @Test("対象外の一覧に書けない名前なら、元に戻して知らせる")
    func unwritableExclusion() throws {
        let before = try snapshot()
        let new = root.appending(path: "基盤>_20万円")
        #expect(throws: FolderWriter.unwritableExclusion) {
            try FolderWriter.perform([
                .rename(self.budget, to: new),
                .renameExclusions(
                    in: self.root,
                    [FolderRename(from: FolderPath(["科研費A_10万円"]), to: FolderPath(["基盤>_20万円"]))]),
            ])
        }
        #expect(try snapshot() == before)
    }

    @Test("元に戻すのにも失敗したら、途中の状態だと知らせ、戻せる分は戻す")
    func leftHalfway() throws {
        var count = 0
        #expect(throws: FolderWriteError.leftHalfway) {
            try FolderWriter.perform(self.steps) { source, destination in
                count += 1
                // 1 回目だけ成功させる。予算の改名と、段階の名前を戻すのに失敗する
                guard count == 1 else { throw FolderWriteError.notPermitted }
                try FolderWriter.move(source, to: destination)
            }
        }
        let after = try snapshot()
        #expect(after["科研費A_10万円/10_相談中/机_3000円"] != nil)
        #expect(after["科研費A_10万円/残額の計算.txt"] == Data(Self.rules.utf8))
        #expect(after[ExclusionList.fileName] == Data(Self.exclusions.utf8))
    }

    @Test("どちらのファイルも無ければ、作らない")
    func withoutFiles() throws {
        try FileManager.default.removeItem(at: budget.appending(path: "残額の計算.txt"))
        try FileManager.default.removeItem(at: root.appending(path: ExclusionList.fileName))
        try FolderWriter.perform(steps)
        #expect(try snapshot().keys.allSatisfy { !$0.hasSuffix(".txt") })
    }

    @Test("大文字と小文字だけの違いにも変えられる")
    func onlyCase() throws {
        let (old, new) = (root.appending(path: "abc_5万円"), root.appending(path: "ABC_5万円"))
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: false)
        try FolderWriter.perform([.rename(old, to: new)])
        #expect(try snapshot()["ABC_5万円"] != nil)
    }

    /// 本物のゴミ箱の代わり
    private func remove(_ url: URL) throws { try FileManager.default.removeItem(at: url) }

    private var stageSteps: [FolderStep] {
        [
            .discard(budget.appending(path: "20_発注済")),
            .create(budget.appending(path: "20_見積中")),
            .setRules(
                in: budget,
                [
                    RuleChange(stage: "見積中", old: nil, new: false),
                    RuleChange(stage: "検討中", old: false, new: nil),
                ]),
        ]
    }

    @Test("段階を消し、作り、残額の設定を変える。逆の順に行うと、同じ段階と設定に戻る")
    func stagesAndRules() throws {
        let before = try snapshot()
        try FolderWriter.perform(stageSteps, trash: remove)
        let after = try snapshot()
        #expect(after["科研費A_10万円/20_見積中"] != nil)
        #expect(after["科研費A_10万円/20_発注済"] == nil)
        let file = budget.appending(path: "残額の計算.txt")
        let rules = BalanceRules(text: try String(contentsOf: file, encoding: .utf8))
        #expect(rules["見積中"] == false)
        #expect(rules["検討中"] == nil)

        try FolderWriter.perform(stageSteps.reversed().map(\.reversed), trash: remove)
        #expect(Set(try snapshot().keys) == Set(before.keys))
        let restored = BalanceRules(text: try String(contentsOf: file, encoding: .utf8))
        #expect(restored["見積中"] == nil)
        #expect(restored["検討中"] == false)
    }

    @Test("消す段階に、読み取りに出てこないファイルが入っていれば、消さずに元に戻す")
    func discardFilled() throws {
        try Data("x".utf8).write(to: budget.appending(path: "20_発注済/控え.txt"))
        let before = try snapshot()
        #expect(throws: FolderWriteError.notEmpty) {
            try FolderWriter.perform(
                [
                    .create(self.budget.appending(path: "30_見積中")),
                    .discard(self.budget.appending(path: "20_発注済")),
                ], trash: self.remove)
        }
        #expect(try snapshot() == before)
    }

    @Test("作る場所に同じ名前があれば、消した段階も作り直す")
    func createTaken() throws {
        let before = try snapshot()
        #expect(throws: FolderWriteError.nameTaken) {
            try FolderWriter.perform(
                [
                    .discard(self.budget.appending(path: "20_発注済")),
                    .create(self.budget.appending(path: "10_検討中")),
                ], trash: self.remove)
        }
        #expect(try snapshot() == before)
    }
}
