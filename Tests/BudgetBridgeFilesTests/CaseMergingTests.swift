import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 本物のフォルダを一時的に作り、案件をまとめることと、その取り消しを試す
@Suite final class CaseMergingTests {
    private let base: URL
    private let source: URL
    private let target: URL
    private let bin: URL
    private let manager = FileManager.default

    init() throws {
        base = manager.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        source = base.appending(path: "10_未整理/領収書", directoryHint: .isDirectory)
        target = base.appending(path: "20_発注済/電球_500円", directoryHint: .isDirectory)
        bin = base.appending(path: "ゴミ箱", directoryHint: .isDirectory)
        for folder in [source, target, bin] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func put(_ name: String, _ text: String, in folder: URL) throws {
        try Data(text.utf8).write(to: folder.appending(path: name))
    }

    /// 段階の中のすべて。ファイルは中身も含む
    private func snapshot() throws -> [String: String] {
        var found: [String: String] = [:]
        for path in try manager.subpathsOfDirectory(atPath: base.path) where !path.hasPrefix("ゴミ箱") {
            let path = path.precomposedStringWithCanonicalMapping
            if path.hasPrefix("ゴミ箱") { continue }
            let data = try? Data(contentsOf: base.appending(path: path))
            found[path] = data.map { String(decoding: $0, as: UTF8.self) } ?? "フォルダ"
        }
        return found
    }

    private func contents(of folder: URL) throws -> [String: String] {
        var found: [String: String] = [:]
        for name in try manager.contentsOfDirectory(atPath: folder.path) {
            let data = try? Data(contentsOf: folder.appending(path: name))
            found[name.precomposedStringWithCanonicalMapping] =
                data.map { String(decoding: $0, as: UTF8.self) } ?? "フォルダ"
        }
        return found
    }

    private func trash(_ url: URL) throws {
        try manager.moveItem(at: url, to: bin.appending(path: UUID().uuidString))
    }

    @discardableResult private func merge() throws -> MergedCase {
        try FolderWriter.merge(source, into: target, trash: trash)
    }

    private func separate(_ merged: MergedCase) throws {
        try FolderWriter.separate(merged, from: target, trash: trash)
    }

    /// 重なる名前、重なる中身、2 つのメモ、フォルダのすべてが入った 2 つの案件
    private func fill() throws {
        try put("見積書.pdf", "見積", in: target)
        try put("a.pdf", "一", in: target)
        try put("メモ.txt", "購入先: Acme\n", in: target)
        try put("写し.pdf", "見積", in: source)
        try put("a.pdf", "二つ目", in: source)
        try put("領収書.pdf", "領収", in: source)
        try put("メモ.txt", "受信日: 2026-12-22\n", in: source)
        try manager.createDirectory(at: source.appending(path: "写真"), withIntermediateDirectories: false)
        try put("写真/1.jpg", "写真", in: source)
    }

    @Test("書類をすべて移し、同じ中身は 1 つに、同じ名前は番号を付け、メモは両方を残す")
    func merges() throws {
        try fill()
        let merged = try merge()
        #expect(
            try contents(of: target) == [
                "見積書.pdf": "見積", "a.pdf": "一", "a 2.pdf": "二つ目", "領収書.pdf": "領収", "写真": "フォルダ",
                "メモ.txt": "購入先: Acme\n受信日: 2026-12-22\n",
            ])
        #expect(try contents(of: target.appending(path: "写真")) == ["1.jpg": "写真"])
        #expect(!manager.fileExists(atPath: source.path))
        #expect(try manager.contentsOfDirectory(atPath: bin.path).count == 1)
        #expect(merged.separateMemo == nil)
    }

    @Test("取り消すと、ゴミ箱を空にした後でも、2 つの案件が元のとおりに戻る。もう一度まとめることもできる")
    func separates() throws {
        try fill()
        let before = try snapshot()
        let merged = try merge()
        let after = try snapshot()
        for name in try manager.contentsOfDirectory(atPath: bin.path) {
            try manager.removeItem(at: bin.appending(path: name))
        }
        try separate(merged)
        #expect(try snapshot() == before)
        try merge()
        #expect(try snapshot() == after)
    }

    @Test("書類の無い空の案件も、まとめて元に戻せる")
    func empty() throws {
        let before = try snapshot()
        try separate(try merge())
        #expect(try snapshot() == before)
    }

    @Test("まとめる案件の中にある同じ中身の書類も 1 つにし、取り消すと 2 つに戻る")
    func twinsInSource() throws {
        try put("a.pdf", "同じ", in: source)
        try put("b.pdf", "同じ", in: source)
        let before = try snapshot()
        let merged = try merge()
        #expect(try contents(of: target) == ["a.pdf": "同じ"])
        try separate(merged)
        #expect(try snapshot() == before)
    }

    @Test("空のファイルは同じ書類とみなさず、どちらも残す。取り消すと 2 つに戻る")
    func emptyFiles() throws {
        try put("仕様.txt", "", in: target)
        try put("見積.txt", "", in: source)
        let before = try snapshot()
        let merged = try merge()
        #expect(try contents(of: target) == ["仕様.txt": "", "見積.txt": ""])
        try separate(merged)
        #expect(try snapshot() == before)
    }

    @Test("リンクとその先の案件は、どちらからまとめようとしても、何も変えずに断る")
    func linked() throws {
        try put("請求書.pdf", "請求", in: source)
        let link = base.appending(path: "20_発注済/リンク")
        try manager.createSymbolicLink(at: link, withDestinationURL: source)
        for (from, to) in [(source, link), (link, source)] {
            #expect(throws: FolderWriteError.other("同じ案件です")) {
                try FolderWriter.merge(from, into: to, trash: trash)
            }
        }
        #expect(try contents(of: source) == ["請求書.pdf": "請求"])
        #expect(try manager.destinationOfSymbolicLink(atPath: link.path).hasSuffix("領収書"))
    }

    @Test("メモが片方にしか無ければ、そのまま残す")
    func oneMemo() throws {
        try put("メモ.txt", "受信日: 2026-12-22", in: source)
        let before = try snapshot()
        let merged = try merge()
        #expect(try contents(of: target) == ["メモ.txt": "受信日: 2026-12-22"])
        try separate(merged)
        #expect(try snapshot() == before)
    }

    @Test("UTF-8 で読めないメモは書き換えず、もう片方を別のファイルとして残す", arguments: [true, false])
    func unreadableMemo(isSource: Bool) throws {
        let broken = Data([0x83, 0x81, 0x83, 0x82])
        try put("メモ.txt", "担当: 甲", in: isSource ? target : source)
        try broken.write(to: (isSource ? source : target).appending(path: "メモ.txt"))
        let merged = try merge()
        #expect(merged.separateMemo == "メモ 2.txt")
        let (own, other) = isSource ? ("メモ 2.txt", "メモ.txt") : ("メモ.txt", "メモ 2.txt")
        #expect(try Data(contentsOf: target.appending(path: own)) == broken)
        #expect(try Data(contentsOf: target.appending(path: other)) == Data("担当: 甲".utf8))
        try separate(merged)
        #expect(try manager.contentsOfDirectory(atPath: source.path).count == 1)
        #expect(try manager.contentsOfDirectory(atPath: target.path).count == 1)
    }

    @Test("何番目の移動でできなくなっても、始める前の状態に戻る", arguments: 1...3)
    func rollback(failing: Int) throws {
        try fill()
        let before = try snapshot()
        var count = 0
        #expect(throws: FolderWriteError.notPermitted) {
            try FolderWriter.merge(
                source, into: target,
                move: {
                    count += 1
                    if count == failing { throw FolderWriteError.notPermitted }
                    try FolderWriter.move($0, to: $1)
                }, trash: trash)
        }
        #expect(count >= failing)
        #expect(try snapshot() == before)
    }

    @Test("元の案件をゴミ箱へ移せなければ、移した書類とメモも戻す")
    func rollbackTrash() throws {
        try fill()
        let before = try snapshot()
        #expect(throws: FolderWriteError.self) {
            try FolderWriter.merge(
                source, into: target, trash: { _ in throw CocoaError(.featureUnsupported) })
        }
        #expect(try snapshot() == before)
    }

    @Test("途中で元の案件に何かが入れられたら、ゴミ箱へ移さず、始める前の状態に戻す")
    func addedMeanwhile() throws {
        try fill()
        #expect(throws: FolderWriteError.notEmpty) {
            try FolderWriter.merge(
                source, into: target,
                move: {
                    try FolderWriter.move($0, to: $1)
                    try self.put("後から.pdf", "後", in: self.source)
                }, trash: trash)
        }
        #expect(try contents(of: source)["後から.pdf"] == "後")
        #expect(try contents(of: source)["領収書.pdf"] == "領収")
        #expect(try contents(of: target)["メモ.txt"] == "購入先: Acme\n")
        #expect(try manager.contentsOfDirectory(atPath: bin.path).isEmpty)
    }

    /// まとめた後に、ほかで起きうること
    enum Change: CaseIterable { case added, removed, edited, memo }

    @Test("まとめた後に中が変わっていれば、何も変えずに取り消しを断る", arguments: Change.allCases)
    func changedAfterwards(change: Change) throws {
        try fill()
        let merged = try merge()
        switch change {
        case .added: try put("新しい.pdf", "新", in: target)
        case .removed: try manager.removeItem(at: target.appending(path: "領収書.pdf"))
        case .edited: try put("見積書.pdf", "書き足した見積", in: target)
        case .memo: try put("メモ.txt", "書き換えた", in: target)
        }
        let before = try snapshot()
        #expect(throws: FolderWriteError.notEmpty) { try separate(merged) }
        #expect(try snapshot() == before)
    }

    @Test("元の場所に同じ名前のものがあれば、何も変えずに取り消しを断る")
    func placeTaken() throws {
        try fill()
        let merged = try merge()
        try manager.createDirectory(at: source, withIntermediateDirectories: false)
        let before = try snapshot()
        #expect(throws: FolderWriteError.nameTaken) { try separate(merged) }
        #expect(try snapshot() == before)
    }

    @Test("Finder で開いただけなら、まとめることも取り消すこともできる")
    func openedInFinder() throws {
        try put(".DS_Store", "x", in: source)
        try put("a.pdf", "一", in: source)
        let merged = try merge()
        #expect(try contents(of: target) == ["a.pdf": "一"])
        try put(".DS_Store", "x", in: target)
        try separate(merged)
        #expect(try contents(of: source) == ["a.pdf": "一"])
    }

    @Test("案件が見つからないか、自分自身にまとめようとしたら、何も変えない")
    func refused() throws {
        try fill()
        let before = try snapshot()
        #expect(throws: FolderWriteError.self) {
            try FolderWriter.merge(target, into: target, trash: trash)
        }
        let missing = base.appending(path: "20_発注済/無い案件")
        #expect(throws: FolderWriteError.sourceMissing) {
            try FolderWriter.merge(source, into: missing, trash: trash)
        }
        #expect(throws: FolderWriteError.sourceMissing) {
            try FolderWriter.merge(missing, into: target, trash: trash)
        }
        #expect(try snapshot() == before)
    }
}
