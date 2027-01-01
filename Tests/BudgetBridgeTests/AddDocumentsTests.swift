import BudgetBridgeCore
import BudgetBridgeDocuments
import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、すでにある取引に書類を足す。書類は架空のもので、内蔵モデルは使わない
@MainActor @Suite final class AddDocumentsTests {
    private let base: URL
    private let root: URL
    private let inbox: URL
    private let bin: URL
    private let undoManager = UndoManager()
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])
    private static let desk = FolderPath(["科研費A_10万円", "10_検討中", "机"])
    private static let receipt = "領収書\n領収日 2026/12/22\n領収金額 14,300円"

    private struct Unreadable: Error {}

    /// 件名の案を頼まれた回数
    private actor Asked {
        private(set) var count = 0
        func add() { count += 1 }
    }

    /// 件名の案を頼まれた書類の 1 行目と、同時に頼まれた数
    private actor Suggestions {
        private(set) var asked: [String] = []
        private(set) var peak = 0
        private var running = 0

        func start(_ title: String) {
            asked.append(title)
            running += 1
            peak = max(peak, running)
        }
        func finish() { running -= 1 }
    }

    init() throws {
        base = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        root = base.appending(path: "研究費")
        inbox = base.appending(path: "受け取り")
        bin = base.appending(path: "ゴミ箱")
        for folder in [
            root.appending(path: "科研費A_10万円/10_検討中/電球_500円"),
            root.appending(path: "科研費A_10万円/10_検討中/机"), root.appending(path: "科研費A_10万円/20_発注済"),
            root.appending(path: "科研費A_10万円/80_完了"), inbox, bin,
        ] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: base) }

    /// - Parameters:
    ///   - gates: 開くまで、これを含む書類の読み取りを止める
    ///   - stuck: ゴミ箱へ移せないファイルの名前
    ///   - extracted: 文字を取り出し始めた書類の数
    private func store(
        gates: [String: AsyncStream<Void>] = [:], stuck: String? = nil, extracted: Asked? = nil,
        keepsOriginals: Bool = false, suggest: @escaping DocumentImport.Suggest = { _ in "" }
    ) async throws -> LedgerStore {
        let defaults = TemporaryDefaults()
        defaults.set(keepsOriginals, forKey: "keepsOriginalDocuments")
        let bin = bin
        let store = LedgerStore(
            root: root, defaults: defaults,
            trash: {
                if $0.lastPathComponent == stuck { throw CocoaError(.featureUnsupported) }
                try FileManager.default.moveItem(at: $0, to: bin.appending(path: UUID().uuidString))
            },
            extract: { data in
                let text = String(decoding: data, as: UTF8.self)
                await extracted?.add()
                for (word, gate) in gates where text.contains(word) { for await _ in gate { break } }
                guard text.contains("円") else { throw Unreadable() }
                return DocumentText(
                    lines: text.split(separator: "\n").map(String.init), source: .embedded)
            },
            suggest: suggest)
        store.undoManager = undoManager
        await store.refresh()
        return store
    }

    private func file(_ name: String, _ text: String = AddDocumentsTests.receipt) throws -> URL {
        let url = inbox.appending(path: name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func names(_ path: FolderPath) throws -> Set<String> {
        let folder = path.components.reduce(root) { $0.appending(path: $1) }
        return Set(
            try FileManager.default.contentsOfDirectory(atPath: folder.path)
                .map(\.precomposedStringWithCanonicalMapping))
    }

    /// 元の場所に残っている書類
    private func received() throws -> Set<String> {
        Set(try FileManager.default.contentsOfDirectory(atPath: inbox.path))
    }

    private func wait(until condition: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while try !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("書類を移して詳細を開き、読めた値を入力の途中として出す。フォルダ名は保存するまで変えない")
    func add() async throws {
        let store = try await store()
        let source = try file("領収書.pdf")
        await store.addDocuments([source], to: Self.bulb)
        #expect(try names(Self.bulb) == ["領収書.pdf"])
        #expect(!FileManager.default.fileExists(atPath: source.path))
        #expect(store.problem == nil)
        #expect(store.notice == nil)

        let edit = try #require(store.edit)
        #expect(edit.card.id == Self.bulb)
        #expect(edit.additions == 0)
        #expect(!edit.readings.isReading)
        #expect(edit.draft.date == "2026-12-22")
        #expect(edit.draft.amount == "500円")
        #expect(edit.offers.amounts.map(\.text) == ["14300円"])
        #expect(try names(Self.bulb.parent) == ["電球_500円", "机"])

        await store.save()
        try await wait { store.edit?.card.folderName == "2026-12-22_電球_500円" }
        #expect(store.edit?.isDirty == false)
    }

    @Test("書類の請求書番号を、読み込んだメモの入力に入れる。保存するまでファイルは作らない")
    func invoiceNumber() async throws {
        let store = try await store()
        store.selectedCase = Self.bulb
        await store.addDocuments([try file("a.pdf", "請求書番号 0001\n合計 500円")], to: Self.bulb)
        // メモの読み込みが、書類より後になることもある
        await store.readMemo()
        #expect(store.edit?.memo.edit?.draft.text == "請求書番号: 0001\n")
        #expect(try names(Self.bulb) == ["a.pdf"])

        await store.saveMemo()
        #expect(store.problem == nil)
        #expect(try names(Self.bulb) == ["a.pdf", "メモ.txt"])
        #expect(store.edit?.hasUnsavedInput == false)
    }

    @Test("写しを入れる設定なら、元の書類に触れない。⌘Z で写しだけを片付け、やり直すとまた入る")
    func keepsOriginals() async throws {
        let store = try await store(keepsOriginals: true)
        let undoManager = UndoManager()
        store.undoManager = undoManager
        let source = try file("領収書.pdf")
        await store.addDocuments([source], to: Self.bulb)
        #expect(try names(Self.bulb) == ["領収書.pdf"])
        #expect(FileManager.default.fileExists(atPath: source.path))
        // 残したのは頼まれたとおりなので、片付けられなかったとは知らせない
        #expect(store.problem == nil)

        undoManager.undo()
        try await wait { try names(Self.bulb).isEmpty }
        #expect(FileManager.default.fileExists(atPath: source.path))
        undoManager.redo()
        try await wait { try names(Self.bulb) == ["領収書.pdf"] }
        #expect(FileManager.default.fileExists(atPath: source.path))
    }

    @Test("新しい取引に入れるときも、写しを入れる設定に従う", arguments: [true, false])
    func newCaseFollowsSetting(keepsOriginals: Bool) async throws {
        let store = try await store(keepsOriginals: keepsOriginals)
        let sheets = SheetPresenter { store }
        sheets.importDocuments([try file("領収書.pdf")])
        guard case .newCase(let entry) = sheets.sheet, let documents = entry.documents else {
            Issue.record("書類の画面が開かない")
            return
        }
        await documents.load()
        #expect(documents.documents?.map(\.isMovable) == [!keepsOriginals])
    }

    @Test("ファイルを選ぶ画面で選んだ書類も、落としたときと同じように足す")
    func addChosen() async throws {
        let store = try await store()
        let sources = [try file("領収書.pdf"), try file("b.pdf", "合計 1円")]
        await store.addChosenDocuments(.success(sources), to: Self.bulb)
        #expect(try names(Self.bulb) == ["領収書.pdf", "b.pdf"])
        #expect(try received().isEmpty)
        #expect(store.edit?.draft.date == "2026-12-22")
        #expect(undoManager.undoActionName == "書類の追加")
        #expect(store.problem == nil)
    }

    @Test("書類を選べなければ、何も足さずに理由を出す")
    func chooseFails() async throws {
        let store = try await store()
        await store.addChosenDocuments(.failure(CocoaError(.fileReadNoPermission)), to: Self.bulb)
        #expect(try names(Self.bulb).isEmpty)
        #expect(!undoManager.canUndo)
        #expect(store.problem?.hasPrefix("書類を選べませんでした") == true)
    }

    @Test("⌘Z で書類が元の場所へ戻り、そこから入れた値も消える。やり直すとまた移る")
    func undo() async throws {
        let store = try await store()
        await store.addDocuments([try file("a.pdf"), try file("b.pdf", "合計 1円")], to: Self.bulb)
        #expect(store.edit?.isDirty == true)
        #expect(undoManager.undoActionName == "書類の追加")

        undoManager.undo()
        try await wait { try names(Self.bulb).isEmpty && store.edit?.isDirty == false }
        #expect(try received() == ["a.pdf", "b.pdf"])
        #expect(store.problem == nil)

        undoManager.redo()
        try await wait { try names(Self.bulb) == ["a.pdf", "b.pdf"] && received().isEmpty }
        undoManager.undo()
        try await wait { try names(Self.bulb).isEmpty && received() == ["a.pdf", "b.pdf"] }
    }

    @Test("元の場所に別の書類が置かれていれば、取り消さずに残して知らせる")
    func undoWithoutPlace() async throws {
        let store = try await store()
        await store.addDocuments([try file("a.pdf")], to: Self.bulb)
        _ = try file("a.pdf", "別の書類")
        undoManager.undo()
        try await wait { store.problem != nil }
        #expect(store.problem == "書類を戻す場所に、同じ名前の「a.pdf」があるので、取り消しませんでした")
        #expect(try names(Self.bulb) == ["a.pdf"])
    }

    @Test("元の場所から片付けられなければ、足したうえで、両方に残っていることを知らせる")
    func leftBehind() async throws {
        let store = try await store(stuck: "a.pdf")
        await store.addDocuments([try file("a.pdf"), try file("b.pdf", "合計 1円"), inbox], to: Self.bulb)
        #expect(try names(Self.bulb) == ["a.pdf", "b.pdf"])
        #expect(try received() == ["a.pdf"])
        let lines = try #require(store.problem).split(separator: "\n")
        #expect(lines.first == "3 件のうち 1 件は、足しませんでした")
        #expect(lines.last == "「a.pdf」は取引に入れましたが、元の場所から片付けられず、両方に残っています")
    }

    @Test("番号を付けて足したときも、取り消すのは足した書類だけ")
    func undoNumbered() async throws {
        let store = try await store()
        let own = root.appending(path: "科研費A_10万円/10_検討中/電球_500円/a.pdf")
        try Data("前からある".utf8).write(to: own)
        await store.addDocuments([try file("a.pdf")], to: Self.bulb)
        #expect(try names(Self.bulb) == ["a.pdf", "a 2.pdf"])
        undoManager.undo()
        try await wait { try names(Self.bulb) == ["a.pdf"] }
        #expect(try Data(contentsOf: own) == Data("前からある".utf8))
    }

    @Test("足した後に中身が変わった書類は、取り消さずに残して知らせる")
    func undoTouched() async throws {
        let store = try await store()
        await store.addDocuments([try file("a.pdf")], to: Self.bulb)
        try Data("書き込み".utf8).write(
            to: root.appending(path: "科研費A_10万円/10_検討中/電球_500円/a.pdf"))
        undoManager.undo()
        try await wait { store.problem != nil }
        #expect(store.problem == "「a.pdf」の中身が、足したときと違うので、取り消しませんでした")
        #expect(try names(Self.bulb) == ["a.pdf"])
    }

    @Test("入れられないものがあっても、ほかは足し、理由をまとめて知らせる")
    func partial() async throws {
        let store = try await store()
        await store.addDocuments([try file("a.pdf")], to: Self.bulb)
        await store.addDocuments(
            [try file("写し.pdf"), inbox, try file("b.pdf", "合計 1円")], to: Self.bulb)
        #expect(try names(Self.bulb) == ["a.pdf", "b.pdf"])
        let lines = try #require(store.problem).split(separator: "\n")
        #expect(lines.count == 3)
        #expect(lines[0] == "3 件のうち 2 件は、足しませんでした")
        #expect(lines.contains("「写し.pdf」と同じ中身の書類が「a.pdf」としてすでに入っているので、足しませんでした"))
        #expect(lines.contains("「受け取り」はフォルダなので、書類として入れられません。書類を足しませんでした"))

        // 足せなかった分は、取り消しにも残らない
        undoManager.undo()
        try await wait { try names(Self.bulb) == ["a.pdf"] }
    }

    @Test("1 つも足せなければ、取り消しに残さない")
    func nothingAdded() async throws {
        let store = try await store()
        await store.addDocuments([inbox], to: Self.bulb)
        #expect(store.problem != nil)
        #expect(!undoManager.canUndo)
        #expect(store.edit?.additions == 0)
        #expect(store.edit?.readings.isStarted == false)
    }

    @Test("ほかの取引に入力の途中なら、その入力を残し、足したことを言葉で知らせる")
    func otherEditIsDirty() async throws {
        let store = try await store()
        store.selectedCase = Self.desk
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "机 白" }
        await store.addDocuments([try file("a.pdf")], to: Self.bulb)
        #expect(try names(Self.bulb) == ["a.pdf"])
        #expect(store.edit?.card.id == Self.desk)
        #expect(store.edit?.draft.title == "机 白")
        #expect(store.edit?.draft.date.isEmpty == true)
        #expect(store.heldSelection == nil)
        #expect(store.notice == "「電球_500円」に書類を 1 件足しました")

        await store.move(Self.bulb, to: StageName(Stage(folderName: "20_発注済")!))
        #expect(store.notice == nil)
    }

    @Test("同じ取引に入力の途中なら、打った内容を残して空の欄にだけ入れる")
    func sameEditIsDirty() async throws {
        let store = try await store()
        store.selectedCase = Self.desk
        store.updateEdit(try #require(store.edit).id) { $0.draft.amount = "700円" }
        await store.addDocuments([try file("a.pdf")], to: Self.desk)
        #expect(store.edit?.nameToSave == "2026-12-22_机_700円")
    }

    @Test("読んでいる間に詳細を閉じても、ほかの取引の欄には入れない")
    func closedWhileReading() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let store = try await store(gates: ["領収書": gate.stream])
        let adding = Task { await store.addDocuments([try file("a.pdf")], to: Self.desk) }
        try await wait { store.edit?.readings.isReading == true }
        store.selectedCase = Self.bulb
        gate.continuation.yield()
        try await adding.value
        #expect(store.edit?.card.id == Self.bulb)
        #expect(store.edit?.isDirty == false)
        #expect(store.edit?.offers.isEmpty == true)
    }

    @Test("1 つの読み取りが止まっても、ほかから読めた値は出す")
    func stalled() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let store = try await store(gates: ["止まる": gate.stream])
        let sources = [try file("a.pdf", "止まる 1円"), try file("b.pdf")]
        let adding = Task { await store.addDocuments(sources, to: Self.desk) }
        try await wait { store.edit?.draft.date == "2026-12-22" }
        #expect(store.edit?.readings.isReading == true)
        gate.continuation.yield()
        await adding.value
        #expect(store.edit?.readings.isReading == false)
    }

    @Test("Finder で入れた書類は、頼まれるまで読まない。頼まれたら読み、改名はしない")
    func readInside() async throws {
        let folder = root.appending(path: "科研費A_10万円/10_検討中/机")
        try Data(Self.receipt.utf8).write(to: folder.appending(path: "0001.PDF"))
        try Data("合計 9円".utf8).write(to: folder.appending(path: "控え.txt"))
        let store = try await store()
        store.selectedCase = Self.desk
        await store.refresh()
        #expect(store.edit?.readings.isStarted == false)
        #expect(store.edit?.isDirty == false)

        await store.readDocuments()
        #expect(store.edit?.nameToSave == "2026-12-22_机_14300円")
        #expect(store.edit?.offers.amounts.map(\.text) == ["14300円"])
        #expect(try names(Self.desk) == ["0001.PDF", "控え.txt"])
        #expect(try names(Self.desk.parent) == ["電球_500円", "机"])
        #expect(!undoManager.canUndo)
    }

    @Test("Finder で入れた写真も、頼まれたら読む")
    func readPhotoInside() async throws {
        let folder = root.appending(path: "科研費A_10万円/10_検討中/机")
        try Data(Self.receipt.utf8).write(to: folder.appending(path: "IMG_0001.HEIC"))
        let store = try await store()
        store.selectedCase = Self.desk
        await store.refresh()
        await store.readDocuments()
        #expect(store.edit?.nameToSave == "2026-12-22_机_14300円")
        #expect(try names(Self.desk) == ["IMG_0001.HEIC"])
    }

    @Test("件名が無い取引だけ、件名の案を頼む")
    func suggestsOnlyMissingTitle() async throws {
        try FileManager.default.createDirectory(
            at: root.appending(path: "科研費A_10万円/10_検討中/900円"), withIntermediateDirectories: false)
        let asked = Asked()
        let store = try await store { _ in
            await asked.add()
            return "椅子"
        }
        await store.addDocuments([try file("a.pdf")], to: Self.desk)
        #expect(store.edit?.draft.title == "机")
        #expect(store.edit?.offers.title == nil)
        store.discardInput()
        await store.addDocuments([try file("b.pdf")], to: FolderPath(Self.desk.parent.components + ["900円"]))
        #expect(store.edit?.draft.title == "椅子")
        #expect(await asked.count == 1)
    }

    /// 件名の無い取引を作る
    private func untitled() throws -> FolderPath {
        let path = FolderPath(Self.desk.parent.components + ["900円"])
        try FileManager.default.createDirectory(
            at: path.components.reduce(root) { $0.appending(path: $1) }, withIntermediateDirectories: false)
        return path
    }

    @Test("先に読めた見積書から件名の案が入っても、後から読めた領収書の案に替える")
    func preferredTitle() async throws {
        let item = try untitled()
        let gate = AsyncStream<Void>.makeStream()
        let store = try await store(gates: ["領収書": gate.stream]) { $0.lines[0] + "の件名" }
        let sources = [try file("a.pdf", "見積書\n見積金額 1,000円"), try file("b.pdf")]
        let adding = Task { await store.addDocuments(sources, to: item) }
        defer { gate.continuation.finish() }
        try await wait { store.edit?.draft.title == "見積書の件名" }
        #expect(store.edit?.readings.isReading == true)
        gate.continuation.finish()
        await adding.value
        #expect(store.edit?.draft.title == "領収書の件名")
        #expect(store.edit?.readings.isReading == false)
    }

    @Test("後から足した書類も合わせて優先し、優先の低い書類には頼まない")
    func preferredTitleAcrossAdditions() async throws {
        let item = try untitled()
        let suggestions = Suggestions()
        let store = try await store { text in
            await suggestions.start(text.lines[0])
            await suggestions.finish()
            return text.lines[0] + "の件名"
        }
        await store.addDocuments([try file("a.pdf", "請求書\nご請求金額 1,000円")], to: item)
        #expect(store.edit?.draft.title == "請求書の件名")
        await store.addDocuments([try file("b.pdf", "見積書\n見積金額 1,000円")], to: item)
        #expect(store.edit?.draft.title == "請求書の件名")
        await store.addDocuments([try file("c.pdf")], to: item)
        #expect(store.edit?.draft.title == "領収書の件名")
        #expect(await suggestions.asked == ["請求書", "領収書"])
    }

    @Test("件名の案は 1 つずつ頼む。使えなければ次に優先する書類で試し、使えれば残りには頼まない")
    func suggestsOneByOne() async throws {
        let item = try untitled()
        let suggestions = Suggestions()
        let store = try await store { text in
            await suggestions.start(text.lines[0])
            // ほかの書類が読める時間を空ける
            try? await Task.sleep(for: .milliseconds(200))
            await suggestions.finish()
            // 金額と読まれるので、件名には使えない
            return text.lines[0] == "領収書" ? "500円" : text.lines[0] + "の件名"
        }
        let sources = [
            try file("a.pdf", "見積書\n見積金額 1,000円"), try file("b.pdf", "納品書\n合計 1,000円"),
            try file("c.pdf", "請求書\nご請求金額 1,000円"), try file("d.pdf"),
        ]
        await store.addDocuments(sources, to: item)
        #expect(store.edit?.draft.title == "請求書の件名")
        #expect(store.edit?.readings.isReading == false)
        #expect(await suggestions.peak == 1)
        // 最初の 1 つは、先に読めたもの
        let rest = await suggestions.asked.dropFirst()
        #expect(!rest.contains("見積書") && !rest.contains("納品書"))
    }

    @Test("件名の案を待つ間に人が打った件名は変えず、続けて頼みもしない")
    func typedWhileSuggesting() async throws {
        let item = try untitled()
        let gate = AsyncStream<Void>.makeStream()
        let suggestions = Suggestions()
        let store = try await store { text in
            await suggestions.start(text.lines[0])
            for await _ in gate.stream { break }
            return "500円"
        }
        let sources = [try file("a.pdf"), try file("b.pdf", "請求書\nご請求金額 1,000円")]
        let adding = Task { await store.addDocuments(sources, to: item) }
        defer { gate.continuation.finish() }
        try await wait { store.edit?.offers.amounts.count == 2 }
        #expect(store.edit?.readings.isReading == true)
        store.updateEdit(try #require(store.edit).id) { $0.draft.title = "椅子" }
        gate.continuation.finish()
        await adding.value
        #expect(store.edit?.draft.title == "椅子")
        #expect(store.edit?.readings.isReading == false)
        #expect(await suggestions.asked.count == 1)
    }

    @Test("詳細を閉じたら、まだ読んでいない書類は読まない")
    func stopsAfterClosing() async throws {
        let extracted = Asked()
        let gates = (1...4).map { _ in AsyncStream<Void>.makeStream() }
        let words = (1...8).map { "書類\($0)番" }
        let store = try await store(
            gates: Dictionary(uniqueKeysWithValues: zip(words, gates.map(\.stream))), extracted: extracted)
        let sources = try words.map { try file("\($0).pdf", "\($0) 1円") }
        let adding = Task { await store.addDocuments(sources, to: Self.desk) }
        defer { for gate in gates { gate.continuation.finish() } }
        // 同時に読むのは 4 つまでなので、そこで止まる
        let deadline = ContinuousClock.now + .seconds(30)
        while await extracted.count < 4 {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
        store.selectedCase = nil
        #expect(store.edit == nil)
        for gate in gates { gate.continuation.finish() }
        await adding.value
        #expect(await extracted.count == 4)
        #expect(try names(Self.desk).count == 8)
    }

    @Test("取引が見つからなければ、足さずに知らせる")
    func missingCase() async throws {
        let store = try await store()
        try FileManager.default.removeItem(at: root.appending(path: "科研費A_10万円/10_検討中/電球_500円"))
        await store.addDocuments([try file("a.pdf")], to: Self.bulb)
        #expect(store.problem == FolderWriteError.sourceMissing.message(for: .addDocument))
        #expect(try names(Self.bulb.parent) == ["机"])
    }
}
