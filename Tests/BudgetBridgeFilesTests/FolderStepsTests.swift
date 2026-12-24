import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 本物のフォルダを一時的に作って、いくつかにまたがる変更と、途中で失敗したときの巻き戻しを試す
@Suite final class FolderStepsTests {
    private let root: URL
    private var budget: URL { root.appending(path: "科研費A_10万円") }

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["10_検討中/写真", "10_検討中/机_3000円", "20_発注済"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: "科研費A_10万円/\(path)"), withIntermediateDirectories: true)
        }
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
        [
            .rename(budget.appending(path: "10_検討中"), to: budget.appending(path: "10_相談中")),
            .rename(budget, to: root.appending(path: "基盤_20万円")),
        ]
    }

    @Test("段階と予算をまとめて変え、逆の順に行うと完全に元へ戻る")
    func performAndReverse() throws {
        let before = try snapshot()
        try FolderWriter.perform(steps)
        let after = try snapshot()
        #expect(after["基盤_20万円/10_相談中/机_3000円"] != nil)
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
        ]
    }

    @Test("段階を消し、作る。逆の順に行うと、同じ段階に戻る")
    func stages() throws {
        let before = try snapshot()
        try FolderWriter.perform(stageSteps, trash: remove)
        let after = try snapshot()
        #expect(after["科研費A_10万円/20_見積中"] != nil)
        #expect(after["科研費A_10万円/20_発注済"] == nil)

        try FolderWriter.perform(stageSteps.reversed().map(\.reversed), trash: remove)
        #expect(Set(try snapshot().keys) == Set(before.keys))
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

    private var memo: URL { budget.appending(path: "メモ.txt") }

    private func memoSteps(from old: String?, to new: String) -> [FolderStep] {
        [.writeMemo(in: budget, from: old, to: new)] + steps
    }

    @Test("メモも一緒に変え、逆の順に行うと元の中身に戻る。元が無ければ、ファイルも無くなる", arguments: [nil, "終了: 2027-01-31\r\n"])
    func memo(old: String?) throws {
        try old.map { try Data($0.utf8).write(to: memo) }
        let before = try snapshot()
        let steps = memoSteps(from: old, to: "終了: 2027-02-28\n")
        try FolderWriter.perform(steps, trash: remove)
        #expect(try snapshot()["基盤_20万円/メモ.txt"] == Data("終了: 2027-02-28\n".utf8))
        try FolderWriter.perform(steps.reversed().map(\.reversed), trash: remove)
        #expect(try snapshot() == before)
    }

    @Test("予算の改名に失敗したら、書いたメモも元に戻す", arguments: [nil, "終了: 2027-01-31\n"])
    func memoRollback(old: String?) throws {
        try old.map { try Data($0.utf8).write(to: memo) }
        try FileManager.default.createDirectory(
            at: root.appending(path: "基盤_20万円/資料"), withIntermediateDirectories: true)
        let before = try snapshot()
        #expect(throws: FolderWriteError.nameTaken) {
            try FolderWriter.perform(self.memoSteps(from: old, to: "終了: 2027-02-28\n"), trash: self.remove)
        }
        #expect(try snapshot() == before)
    }

    @Test("画面で見たときとメモが違えば、何も変えない", arguments: [nil, "終了: 2027-01-31\n"])
    func memoChanged(old: String?) throws {
        try Data("ほかで書いた".utf8).write(to: memo)
        let before = try snapshot()
        #expect(throws: FolderWriteError.memoChanged) {
            try FolderWriter.perform(self.memoSteps(from: old, to: "終了: 2027-02-28\n"), trash: self.remove)
        }
        #expect(try snapshot() == before)
    }

    @Test("足したメモがほかで書き足されていたら、取り消しでも捨てない")
    func memoKept() throws {
        let step = FolderStep.writeMemo(in: budget, from: nil, to: "終了: 2027-02-28\n")
        try FolderWriter.perform([step], trash: remove)
        try Data("終了: 2027-02-28\n\n大事な控え".utf8).write(to: memo)
        let before = try snapshot()
        #expect(throws: FolderWriteError.memoChanged) {
            try FolderWriter.perform([step.reversed], trash: self.remove)
        }
        #expect(try snapshot() == before)
    }
}
