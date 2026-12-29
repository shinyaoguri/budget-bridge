import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 書類が失われないかを確かめる一時的なテスト。期待どおりなら安全
@Suite(.serialized) final class LossReviewTests {
    private let base: URL
    private let source: URL
    private let target: URL
    private let bin: URL
    private let manager = FileManager.default

    init() throws {
        base = manager.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        source = base.appending(path: "10_A/元", directoryHint: .isDirectory)
        target = base.appending(path: "20_B/先", directoryHint: .isDirectory)
        bin = base.appending(path: "bin", directoryHint: .isDirectory)
        for folder in [source, target, bin] {
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    private func trash(_ url: URL) throws {
        try manager.moveItem(at: url, to: bin.appending(path: UUID().uuidString))
    }
    private func put(_ name: String, _ text: String, in folder: URL) throws {
        try Data(text.utf8).write(to: folder.appending(path: name))
    }
    private func files(_ folder: URL) throws -> [String: String] {
        var found: [String: String] = [:]
        for name in try manager.contentsOfDirectory(atPath: folder.path) where !name.hasPrefix(".") {
            let data = try? Data(contentsOf: folder.appending(path: name))
            found[name] = data.map { String(decoding: $0, as: UTF8.self) } ?? "folder"
        }
        return found
    }

    @Test func googleDocOriginalIsKept() throws {
        let file = base.appending(path: "見積.gdoc")
        try Data(#"{"doc_id":"DUMMY"}"#.utf8).write(to: file)
        let document = try SourceDocument.read(file).document
        _ = try FolderWriter.add(document, to: target, trash: trash)
        #expect(manager.fileExists(atPath: file.path), "gdoc original was trashed")
    }

    @Test func emptyFilesAreNotTwins() throws {
        try put("仕様.gdoc", "", in: target)
        try put("見積.gdoc", "", in: source)
        _ = try FolderWriter.merge(source, into: target, trash: trash)
        #expect(try files(target).count == 2, "empty file treated as twin")
    }

    @Test func mergeIntoLinkToItself() throws {
        try put("請求書.pdf", "中身", in: source)
        let link = base.appending(path: "20_B/リンク")
        try manager.createSymbolicLink(at: link, withDestinationURL: source)
        do {
            _ = try FolderWriter.merge(source, into: link, trash: trash)
            print("REVIEW merge into link succeeded")
        } catch { print("REVIEW merge into link refused: \(error)") }
        #expect(manager.fileExists(atPath: source.appending(path: "請求書.pdf").path), "real folder was trashed")
    }

    @Test func mergeFromLinkToTarget() throws {
        try put("請求書.pdf", "中身", in: target)
        let link = base.appending(path: "10_A/リンク")
        try manager.createSymbolicLink(at: link, withDestinationURL: target)
        do { _ = try FolderWriter.merge(link, into: target, trash: trash) } catch { print("REVIEW \(error)") }
        #expect(try files(target) == ["請求書.pdf": "中身"])
    }

    @Test func mergedMemoKeepsShortNote() throws {
        try put("メモ.txt", "購入先: A\n\n支払いは未済\n", in: target)
        try put("メモ.txt", "購入先: B\n\n済\n", in: source)
        _ = try FolderWriter.merge(source, into: target, trash: trash)
        let memo = try #require(try files(target)["メモ.txt"])
        #expect(memo.contains("\n済"), "\(memo)")
    }

    @Test func normalizationAndCase() throws {
        let nfd = "ガイド.pdf".decomposedStringWithCanonicalMapping
        let nfc = "ガイド.pdf".precomposedStringWithCanonicalMapping
        try put(nfd, "先客", in: target)
        try put("ABC.pdf", "先客2", in: target)
        let outside = base.appending(path: nfc)
        try Data("新しい".utf8).write(to: outside)
        _ = try FolderWriter.add(SourceDocument.read(outside).document, to: target, trash: trash)
        try put(nfc, "まとめる方", in: source)
        try put("abc.pdf", "まとめる方2", in: source)
        _ = try FolderWriter.merge(source, into: target, trash: trash)
        #expect(Set(try files(target).values) == ["先客", "先客2", "新しい", "まとめる方", "まとめる方2"])
    }

    @Test func finderTagsSurvive() throws {
        let file = base.appending(path: "a.pdf")
        try Data("a".utf8).write(to: file)
        let key = "com.apple.metadata:_kMDItemUserTags"
        let tag = Array(try PropertyListSerialization.data(fromPropertyList: ["赤"], format: .binary, options: 0))
        #expect(setxattr(file.path, key, tag, tag.count, 0, 0) == 0)
        let added = try FolderWriter.add(SourceDocument.read(file).document, to: target, trash: trash)
        #expect(getxattr(target.appending(path: added.name).path, key, nil, 0, 0, 0) > 0, "tags dropped")
    }

    @Test func otherAppsLibraryInHome() {
        let file = URL.homeDirectory.appending(path: "Zotero/storage/ABCD1234/論文.pdf")
        #expect(SourceDocument.isManagedByApp(file), "Zotero storage would be moved")
    }

    @Test func lockedMemoAndDocuments() throws {
        try put("メモ.txt", "前", in: target)
        try put("a.pdf", "a", in: source)
        let memo = target.appending(path: "メモ.txt")
        #expect(chflags(memo.path, UInt32(UF_IMMUTABLE)) == 0)
        do {
            try FolderWriter.saveMemo("後", in: target, replacing: "前")
            print("REVIEW locked memo was saved")
        } catch { print("REVIEW locked memo: \(error)") }
        print("REVIEW locked memo files \(try files(target))")
        #expect(try files(target)["メモ.txt"] != nil)
        chflags(memo.path, 0)

        let document = source.appending(path: "a.pdf")
        #expect(chflags(document.path, UInt32(UF_IMMUTABLE)) == 0)
        do { _ = try FolderWriter.merge(source, into: target, trash: trash) } catch { print("REVIEW \(error)") }
        #expect(manager.fileExists(atPath: document.path))
        chflags(document.path, 0)
    }

    /// ほかのアプリが、同じ名前のファイルを同時に置き続ける
    @Test func race() throws {
        let target = target
        let count = 300
        let done = DispatchGroup()
        nonisolated(unsafe) var placed: [String] = []
        DispatchQueue.global().async(group: done) {
            for number in 1...count {
                let name = number == 1 ? "請求書.pdf" : "請求書 \(number).pdf"
                let descriptor = open(
                    target.appending(path: name).path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
                guard descriptor >= 0 else { continue }
                let text = "外\(number)"
                _ = text.withCString { write(descriptor, $0, strlen($0)) }
                close(descriptor)
                placed.append(text)
            }
        }
        var added: [String] = []
        for number in 1...60 {
            let folder = base.appending(path: "落とす\(number)")
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "請求書.pdf")
            try Data("アプリ\(number)".utf8).write(to: file)
            do {
                _ = try FolderWriter.add(SourceDocument.read(file).document, to: target, trash: trash)
                added.append("アプリ\(number)")
            } catch {
                print("REVIEW race \(error)")
                #expect(manager.fileExists(atPath: file.path))
            }
        }
        done.wait()
        let found = Set(try files(target).values)
        #expect(found.isSuperset(of: placed))
        #expect(found.isSuperset(of: added))
        print("REVIEW race placed \(placed.count) added \(added.count)")
    }

    static let volumes = (ProcessInfo.processInfo.environment["BB_VOLUMES"] ?? "").split(separator: ":")
        .map(String.init)

    /// 本物のゴミ箱を使い、ほかの形式のディスクで一通り行う
    @Test(arguments: volumes) func otherVolume(path: String) throws {
        let root = URL(filePath: path).appending(path: "研究費-\(UUID().uuidString.prefix(6))")
        let one = root.appending(path: "10_A/案件", directoryHint: .isDirectory)
        let two = root.appending(path: "20_B/案件", directoryHint: .isDirectory)
        for folder in [one, two] { try manager.createDirectory(at: folder, withIntermediateDirectories: true) }
        try put("請求書.pdf", "一", in: one)
        try put("請求書.pdf", "二", in: two)
        try put("メモ.txt", "前", in: one)

        func attempt(_ label: String, _ body: () throws -> Void) {
            do {
                try body()
                print("REVIEW \(path) \(label): ok")
            } catch { print("REVIEW \(path) \(label): \(error)") }
        }
        attempt("move onto taken") { try FolderWriter.move(one, to: two) }
        #expect(try files(one) == ["請求書.pdf": "一", "メモ.txt": "前"])
        #expect(try files(two) == ["請求書.pdf": "二"])
        attempt("save memo") { try FolderWriter.saveMemo("後", in: one, replacing: "前") }
        print("REVIEW \(path) after memo \(try files(one))")
        #expect(["前", "後"].contains(try files(one)["メモ.txt"] ?? ""))
        attempt("stale memo") { try FolderWriter.saveMemo("上書き", in: one, replacing: "古い") }
        #expect(["前", "後"].contains(try files(one)["メモ.txt"] ?? ""))

        // Mac の中から、この形式のディスクの案件へ
        let inside = base.appending(path: "請求書.pdf")
        try Data("Mac".utf8).write(to: inside)
        attempt("add from Mac") {
            let added = try FolderWriter.add(SourceDocument.read(inside).document, to: one)
            print("REVIEW \(path) add moved=\(added.isMoved) name=\(added.name)")
        }
        #expect(try files(one)["請求書.pdf"] == "一")
        #expect(
            try files(one).values.contains("Mac") || manager.fileExists(atPath: inside.path))

        // この形式のディスクから、Mac の中の案件へ
        let outside = root.appending(path: "領収書.pdf")
        try Data("USB".utf8).write(to: outside)
        attempt("add to Mac") {
            let added = try FolderWriter.add(SourceDocument.read(outside).document, to: target)
            print("REVIEW \(path) add moved=\(added.isMoved)")
        }
        #expect(try files(target).values.contains("USB") || manager.fileExists(atPath: outside.path))

        attempt("create over taken") { try FolderWriter.create(two, memo: Data("x".utf8)) }
        #expect(try files(two) == ["請求書.pdf": "二"])
        attempt("merge") { _ = try FolderWriter.merge(one, into: two) }
        let left = (try? files(one).values.map { $0 }) ?? []
        #expect(Set(left + (try files(two).values)).isSuperset(of: ["一", "二"]))
        print("REVIEW \(path) end one=\((try? files(one)) ?? [:]) two=\(try files(two))")

        // 空きが足りない
        let big = base.appending(path: "大きい.pdf")
        try Data(count: 60_000_000).write(to: big)
        attempt("no space") {
            _ = try FolderWriter.add(SourceDocument.read(big).document, to: two, trash: trash)
        }
        #expect(manager.fileExists(atPath: big.path), "original trashed though no space")
        #expect(try manager.contentsOfDirectory(atPath: two.path).allSatisfy { !$0.hasPrefix("大きい") })
        attempt("trash whole") { try FolderWriter.discardWithContents(root) }
        print("REVIEW \(path) root exists \(manager.fileExists(atPath: root.path))")
    }
}
