import AppKit
import BudgetBridgeCore
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、書類を入れた案件の作成を試す
@MainActor @Suite final class ImportDocumentsTests {
    private let base: URL
    private let root: URL
    private let inbox: URL
    private let bin: URL
    private let undoManager = UndoManager()
    private static let desk = FolderPath(["科研費A_10万円", "10_検討中", "机_700円"])

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        root = base.appending(path: "研究費")
        inbox = base.appending(path: "受け取り")
        bin = base.appending(path: "ゴミ箱")
        for folder in [
            root.appending(path: "科研費A_10万円/10_検討中"), root.appending(path: "科研費A_10万円/80_完了"), inbox, bin,
        ] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    /// - Parameter stuck: ゴミ箱へ移せないファイルの名前
    private func store(stuck: String? = nil) async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "ImportDocumentsTests-\(UUID().uuidString)"))
        let bin = bin
        let store = LedgerStore(
            defaults: defaults,
            trash: {
                if $0.lastPathComponent == stuck { throw CocoaError(.featureUnsupported) }
                try FileManager.default.moveItem(at: $0, to: bin.appending(path: UUID().uuidString))
            })
        store.undoManager = undoManager
        await store.choose(root)
        return store
    }

    private func newCase(_ store: LedgerStore) throws -> NewCase {
        var new = NewCase(in: try #require(store.ledger))
        new.draft.title = "机"
        new.draft.amount = "700円"
        return new
    }

    private func file(_ name: String, _ text: String = "中身", in folder: String = "") throws -> URL {
        let parent = inbox.appending(path: folder)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let url = parent.appending(path: name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func names(_ path: String) throws -> Set<String> {
        Set(
            try FileManager.default.contentsOfDirectory(atPath: root.appending(path: path).path)
                .map(\.precomposedStringWithCanonicalMapping))
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    // MARK: 読む

    @Test("すべて読めるまで、作れる状態にしない。読めないものは、外すと作れる")
    func loading() async throws {
        let documents = DocumentImport([try file("請求書.pdf"), inbox, inbox.appending(path: "無い.pdf")])
        #expect(documents.documents == nil)
        #expect(!documents.hasFailure)
        await documents.load()
        #expect(documents.documents == nil)
        #expect(documents.hasFailure)

        documents.shown = documents.entries[1].id
        documents.remove(documents.entries[1].id)
        #expect(documents.shownEntry?.name == "無い.pdf")
        documents.remove(documents.entries[1].id)
        #expect(documents.shownEntry?.name.precomposedStringWithCanonicalMapping == "請求書.pdf")
        #expect(documents.documents?.count == 1)
        #expect(!documents.hasFailure)
        // 最後の 1 つは外せない
        documents.remove(documents.entries[0].id)
        #expect(documents.entries.count == 1)
    }

    @Test("同じ書類は 1 つにし、別の書類が同じ名前なら番号を付ける")
    func sameName() async throws {
        let one = try file("a.pdf", "一")
        let documents = DocumentImport([one, one, try file("a.pdf", "二", in: "別")])
        await documents.load()
        #expect(documents.documents?.map(\.name) == ["a.pdf", "a 2.pdf"])
    }

    @Test("1 つの取得が止まっても、ほかは読める。止まっているものを外せる")
    func stalled() async throws {
        let stuck = try file("止まる.pdf")
        let gate = DispatchSemaphore(value: 0)
        let documents = DocumentImport([stuck, try file("a.pdf"), try file("b.pdf")]) { url in
            if url == stuck { gate.wait() }
            return try SourceDocument.read(url)
        }
        let loading = Task { await documents.load() }
        try await wait {
            documents.entries.dropFirst().allSatisfy { if case .ready = $0.state { true } else { false } }
        }
        #expect(documents.documents == nil)
        documents.remove(documents.entries[0].id)
        #expect(documents.documents?.map(\.name) == ["a.pdf", "b.pdf"])
        gate.signal()
        await loading.value
        #expect(documents.entries.count == 2)
    }

    // MARK: 作る

    @Test("書類を移した案件ができて、詳細が開く。⌘Z で書類が元の場所へ戻り、やり直すとまたできる")
    func createAndUndo() async throws {
        let store = try await store()
        let source = try file("請求書.pdf")
        let documents = DocumentImport([source])
        await documents.load()
        #expect(await store.create(try newCase(store), documents: try #require(documents.documents)))
        try await wait { store.selectedCase == Self.desk }
        #expect(try names("科研費A_10万円/10_検討中/机_700円") == ["請求書.pdf"])
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(undoManager.undoActionName == "案件の作成")

        undoManager.undo()
        try await wait { store.ledger?.cards.isEmpty == true }
        #expect(try names("科研費A_10万円/10_検討中").isEmpty)
        #expect(try Data(contentsOf: source) == Data("中身".utf8))
        #expect(store.problem == nil)

        undoManager.redo()
        try await wait { store.ledger?.cards.count == 1 }
        #expect(try names("科研費A_10万円/10_検討中/机_700円") == ["請求書.pdf"])
        #expect(!FileManager.default.fileExists(atPath: source.path))
    }

    @Test("元の場所から片付けられなくても案件はできて、両方に残っていることを知らせる")
    func leftBehind() async throws {
        let store = try await store(stuck: "a.pdf")
        let source = try file("a.pdf")
        let documents = DocumentImport([source])
        await documents.load()
        #expect(await store.create(try newCase(store), documents: try #require(documents.documents)))
        #expect(store.problem == "「a.pdf」は案件に入れましたが、元の場所から片付けられず、両方に残っています")
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test("作る前に、元の書類がどうなるかを、移すものと写すものに分けて伝える")
    func importNote() throws {
        let moving = try SourceDocument.read(try file("a.pdf")).document
        let kept = try SourceDocument.read(try file("b.pdf"), keepsOriginal: true).document
        #expect(SourceDocument.importNote(for: [moving]) == "書類 1 件を案件へ移します。元の場所からは無くなります")
        #expect(SourceDocument.importNote(for: [kept]) == "書類 1 件の写しを入れます。元の書類は変わりません")
        #expect(
            SourceDocument.importNote(for: [moving, kept])
                == "書類 1 件を案件へ移し、1 件は写しを入れます。元の書類は変わりません")
    }

    @Test("作った後に書類が加わっていれば、取り消さずに残して知らせる")
    func undoTouched() async throws {
        let store = try await store()
        let documents = DocumentImport([try file("請求書.pdf")])
        await documents.load()
        #expect(await store.create(try newCase(store), documents: try #require(documents.documents)))
        try await wait { store.selectedCase == Self.desk }
        try Data().write(to: root.appending(path: "科研費A_10万円/10_検討中/机_700円/領収書.pdf"))

        undoManager.undo()
        try await wait { store.problem != nil }
        #expect(store.problem == FolderWriteError.notEmpty.message(for: .uncreate))
        #expect(try names("科研費A_10万円/10_検討中/机_700円") == ["請求書.pdf", "領収書.pdf"])
    }

    @Test("1 枚ずつ作ると、案件ごとに確定する。取り消しも 1 件ずつ")
    func createSeparately() async throws {
        let store = try await store()
        let documents = DocumentImport([
            try file("請求書.pdf"), try file("領収書.pdf"), try file("見積書.pdf"),
        ])
        await documents.load()
        documents.group(.separate)
        var new = try newCase(store)
        #expect(await store.create(new, documents: try #require(documents.documents)))
        #expect(documents.advance())
        new = new.following()
        new.draft.title = "棚"
        #expect(await store.create(new, documents: try #require(documents.documents)))
        // 3 枚目は作らずにやめる
        try await wait { store.ledger?.cards.count == 2 }
        #expect(try names("科研費A_10万円/10_検討中") == ["机_700円", "棚"])
        #expect(try names("科研費A_10万円/10_検討中/机_700円") == ["請求書.pdf"])
        #expect(try names("科研費A_10万円/10_検討中/棚") == ["領収書.pdf"])

        undoManager.undo()
        try await wait { store.ledger?.cards.count == 1 }
        #expect(try names("科研費A_10万円/10_検討中") == ["机_700円"])
        undoManager.undo()
        try await wait { store.ledger?.cards.isEmpty == true }
        #expect(store.problem == nil)
    }

    @Test("元の書類が無くなっていれば、やり直さずに知らせる")
    func redoWithoutSource() async throws {
        let store = try await store()
        let source = try file("a.pdf")
        let documents = DocumentImport([source])
        await documents.load()
        #expect(await store.create(try newCase(store), documents: try #require(documents.documents)))
        try await wait { store.selectedCase == Self.desk }
        undoManager.undo()
        try await wait { store.ledger?.cards.isEmpty == true }
        try FileManager.default.removeItem(at: source)

        undoManager.redo()
        try await wait { store.problem != nil }
        #expect(
            store.problem == FolderWriteError.document(name: "a.pdf", .missing).message(for: .create))
        #expect(try names("科研費A_10万円/10_検討中").isEmpty)
        try await wait { !undoManager.canUndo }
    }

    // MARK: 落とす

    @Test("Finder からは、写さずに元の場所を受け取る", arguments: [true, false])
    func dropFile(isPDF: Bool) async throws {
        let source = try file("a.pdf")
        let provider = NSItemProvider()
        if isPDF {
            // Finder は、PDF と画像を場所では渡さず、その場で開ける中身として渡す
            provider.registerFileRepresentation(
                forTypeIdentifier: "com.adobe.pdf", fileOptions: .openInPlace, visibility: .all
            ) {
                $0(source, true, nil)
                return nil
            }
        } else {
            provider.registerObject(source as NSURL, visibility: .all)
        }
        guard case .document(let url) = await DroppedItem.load(from: provider) else {
            Issue.record("書類として受け取れない")
            return
        }
        #expect(url.resolvingSymlinksInPath() == source.resolvingSymlinksInPath())
    }

    @Test("番号で表した場所は、名前の分かる場所に直して受け取る")
    func dropFileReference() async throws {
        let source = try file("a.pdf")
        let reference = try #require((source as NSURL).fileReferenceURL() as NSURL?)
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: "public.file-url", visibility: .all) {
            $0(reference.dataRepresentation, nil)
            return nil
        }
        guard case .document(let url) = await DroppedItem.load(from: provider) else {
            Issue.record("書類として受け取れない")
            return
        }
        #expect(url.lastPathComponent == "a.pdf")
    }

    @Test("メールの添付のような中身だけの書類は、消えない場所に写して受け取る")
    func dropData() async throws {
        let provider = NSItemProvider()
        let text = Data("中身".utf8)
        provider.suggestedName = "請求書"
        provider.registerDataRepresentation(forTypeIdentifier: "com.adobe.pdf", visibility: .all) {
            $0(text, nil)
            return nil
        }
        guard case .document(let url) = await DroppedItem.load(from: provider) else {
            Issue.record("書類として受け取れない")
            return
        }
        #expect(try Data(contentsOf: url) == text)
        #expect(url.pathExtension == "pdf")

        // 元の場所が無いので、案件に入れても片付けず、残っているとも知らせない。やり直しで使う
        let store = try await store()
        let documents = DocumentImport([url])
        await documents.load()
        #expect(documents.documents?.map(\.isMovable) == [false])
        #expect(await store.create(try newCase(store)))
        await store.addDocuments([url], to: Self.desk)
        #expect(try names("科研費A_10万円/10_検討中/机_700円") == [url.lastPathComponent])
        #expect(store.problem == nil)
        #expect(FileManager.default.fileExists(atPath: url.path))

        // 受け取ったものをまとめて消すので、受け取りを使うテストはここに置く。分けると並行して動き、互いに消し合う
        ReceivedFiles.removeAll()
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test("案件は、今までどおり案件として受け取る")
    func dropCase() async throws {
        let provider = NSItemProvider()
        let reference = CaseReference([Self.desk])
        provider.register(reference)
        #expect(await DroppedItem.load(from: provider) == .cases([Self.desk]))
    }

    @Test("ただの文字や、渡すのに失敗したものは受け取らない")
    func dropOther() async throws {
        #expect(await DroppedItem.load(from: NSItemProvider(object: "文字" as NSString)) == nil)
        let broken = NSItemProvider()
        broken.registerDataRepresentation(forTypeIdentifier: "com.adobe.pdf", visibility: .all) {
            $0(nil, CocoaError(.fileReadUnknown))
            return nil
        }
        #expect(await DroppedItem.load(from: broken) == nil)
    }
}
