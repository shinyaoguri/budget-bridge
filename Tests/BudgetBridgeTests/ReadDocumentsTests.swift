import BudgetBridgeCore
import BudgetBridgeDocuments
import CryptoKit
import Foundation
import Testing

@testable import BudgetBridge
@testable import BudgetBridgeFiles

/// 書類から読めた値を、取り込みの画面へ渡すところ。書類はすべて架空のもので、内蔵モデルは使わない
@MainActor @Suite struct ReadDocumentsTests {
    private static let invoice = "請求書\n請求日 2026/12/01\nご請求金額 14,080円"
    private static let receipt = "領収書\n領収日 2026/12/22\n領収金額 14,300円"

    /// 件名の案を頼まれた書類の、1 行目の記録
    private actor Asked {
        private(set) var titles: [String] = []
        func add(_ title: String) { titles.append(title) }
    }

    private struct Unreadable: Error {}

    /// - Parameters:
    ///   - files: 名前と中身。中身が空なら、文字を読めない書類とする
    ///   - gates: 開くまで、その名前の書類の取得を止める
    private func documents(
        _ files: [(name: String, text: String)], gates: [String: DispatchSemaphore] = [:],
        suggest: @escaping DocumentImport.Suggest = { _ in "" }
    ) -> DocumentImport {
        let texts = Dictionary(uniqueKeysWithValues: files.map { ($0.name, $0.text) })
        return DocumentImport(
            files.map { URL(filePath: "/架空/\($0.name)") },
            read: { url in
                let name = url.lastPathComponent
                gates[name]?.wait()
                let data = Data((texts[name] ?? "").utf8)
                return (
                    SourceDocument(source: url, digest: SHA256.hash(data: data), name: name, isMovable: true),
                    data
                )
            },
            extract: { data in
                guard !data.isEmpty else { throw Unreadable() }
                let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
                return DocumentText(lines: lines, source: .embedded)
            },
            suggest: suggest)
    }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("書類から金額・日付・件名を読み、種類を写しの名前に付ける")
    func read() async {
        let documents = documents([("0001.pdf", Self.invoice)]) { _ in "机" }
        #expect(documents.isReading)
        #expect(documents.proposal.isEmpty)
        await documents.load()
        #expect(!documents.isReading)
        #expect(documents.proposal.amount?.yen == 14080)
        #expect(documents.proposal.date?.text == "2026-12-01")
        #expect(documents.proposal.title == "机")
        #expect(documents.entries[0].copyName == "請求書_0001.pdf")
        #expect(documents.documents?.map(\.name) == ["請求書_0001.pdf"])
    }

    @Test("文字を読めない書類も、案件には入れられる")
    func unreadable() async {
        let documents = documents([("写真.jpg", "")])
        await documents.load()
        #expect(!documents.isReading)
        #expect(!documents.hasFailure)
        #expect(documents.proposal.isEmpty)
        #expect(documents.documents?.map(\.name) == ["写真.jpg"])
    }

    @Test("件名の案を作れなくても、ほかの値は使える")
    func suggestionFails() async {
        let documents = documents([("0001.pdf", Self.invoice)]) { _ in throw Unreadable() }
        await documents.load()
        #expect(!documents.isReading)
        #expect(documents.proposal.title == nil)
        #expect(documents.proposal.amount?.yen == 14080)
    }

    @Test("件名の案を待つ間は読み取り中とし、入れられない書類は待たない")
    func isReading() async throws {
        let gate = AsyncStream<Void>.makeStream()
        let texts = ["0001.pdf": Self.invoice]
        let documents = DocumentImport(
            ["0001.pdf", "無い.pdf"].map { URL(filePath: "/架空/\($0)") },
            read: { url in
                let name = url.lastPathComponent
                guard let text = texts[name] else { throw DocumentProblem.missing }
                let data = Data(text.utf8)
                return (
                    SourceDocument(source: url, digest: SHA256.hash(data: data), name: name, isMovable: true),
                    data
                )
            },
            extract: { data in
                DocumentText(
                    lines: String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init),
                    source: .embedded)
            },
            suggest: { _ in
                for await _ in gate.stream { break }
                return "机"
            })
        let loading = Task { await documents.load() }
        try await wait { documents.proposal.amount != nil && documents.hasFailure }
        try await Task.sleep(for: .milliseconds(50))
        #expect(documents.isReading)
        gate.continuation.yield()
        await loading.value
        #expect(documents.proposal.title == "机")
        #expect(!documents.isReading)
    }

    @Test("種類を選び直すと、写しの名前が変わり、金額は変わらない。種類なしにもできる")
    func chooseKind() async {
        let documents = documents([("0001.pdf", Self.invoice)])
        await documents.load()
        let id = documents.entries[0].id
        let amount = documents.proposal.amount
        #expect(amount != nil)
        documents.choose(kind: .quotation, for: id)
        #expect(documents.documents?.map(\.name) == ["見積書_0001.pdf"])
        #expect(documents.proposal.amount == amount)
        documents.choose(kind: nil, for: id)
        #expect(documents.documents?.map(\.name) == ["0001.pdf"])
        #expect(documents.proposal.amount == amount)
    }

    @Test("元の名前から種類が分かれば、中身より名前を信じて、名前は変えない")
    func kindInName() async {
        let documents = documents([("見積書_0001.pdf", Self.invoice)])
        await documents.load()
        #expect(documents.entries[0].isKindInName)
        #expect(documents.entries[0].kind == .quotation)
        #expect(documents.documents?.map(\.name) == ["見積書_0001.pdf"])
    }

    @Test("種類を付けた後の名前が重なれば、番号を付ける")
    func sameNameAfterKind() async {
        let documents = documents([("請求書_0001.pdf", Self.invoice), ("0001.pdf", Self.invoice)])
        await documents.load()
        #expect(documents.documents?.map(\.name) == ["請求書_0001.pdf", "請求書_0001 2.pdf"])
    }

    @Test("1 つの取得が止まっても、読めたものから値を出す。優先する書類が後から読めたら替える")
    func progressive() async throws {
        let gate = DispatchSemaphore(value: 0)
        let documents = documents(
            [("a.pdf", Self.receipt), ("b.pdf", Self.invoice)], gates: ["a.pdf": gate]
        ) { $0.lines[0] + "の件名" }
        let loading = Task { await documents.load() }
        try await wait { documents.proposal.title == "請求書の件名" }
        #expect(documents.proposal.amount?.yen == 14080)
        #expect(documents.isReading)

        gate.signal()
        await loading.value
        #expect(documents.proposal.amount?.yen == 14300)
        #expect(documents.proposal.title == "領収書の件名")
        #expect(!documents.isReading)
    }

    @Test("外した書類の値は使わない")
    func remove() async {
        let documents = documents([("a.pdf", Self.receipt), ("b.pdf", Self.invoice)])
        await documents.load()
        #expect(documents.proposal.amount?.yen == 14300)
        documents.remove(documents.entries[0].id)
        #expect(documents.proposal.amounts.map(\.yen) == [14080])
    }

    @Test("件名の案は、優先する書類から順に、使えるものができるまでしか頼まない")
    func suggestOnce() async {
        let asked = Asked()
        let documents = documents([
            ("a.pdf", "見積書\n見積金額 1,000円"), ("b.pdf", Self.invoice), ("c.pdf", Self.receipt),
        ]) { text in
            // ほかの書類が読める時間を空ける
            try? await Task.sleep(for: .milliseconds(200))
            await asked.add(text.lines[0])
            return text.lines[0] == "領収書" ? "500円" : "机"
        }
        await documents.load()
        #expect(documents.proposal.title == "机")
        // 最初の 1 つは、先に読めたもの。領収書の案は使えないので、請求書でも頼む
        let titles = await asked.titles
        #expect(titles.contains("領収書") && titles.contains("請求書"))
        #expect(titles.count == Set(titles).count)
        #expect(!titles.dropFirst().contains("見積書"))
    }

    // MARK: 1 枚ずつ別の案件にする

    @Test("1 枚ずつにすると、今の書類の値だけを使い、順に進む。最後の次は無い")
    func separate() async {
        let documents = documents([("a.pdf", Self.receipt), ("b.pdf", Self.invoice)])
        await documents.load()
        #expect(documents.canRegroup)
        #expect(documents.position == nil)
        #expect(!documents.hasNext)
        #expect(!documents.advance())

        documents.group(.separate)
        #expect(documents.position?.number == 1 && documents.position?.total == 2)
        #expect(documents.documents?.map(\.name) == ["領収書_a.pdf"])
        #expect(documents.proposal.amounts.map(\.yen) == [14300])

        #expect(documents.advance())
        #expect(documents.position?.number == 2)
        #expect(documents.shownEntry?.name == "b.pdf")
        #expect(documents.documents?.map(\.name) == ["請求書_b.pdf"])
        #expect(documents.proposal.amounts.map(\.yen) == [14080])
        #expect(!documents.hasNext)
        #expect(!documents.advance())
        #expect(documents.position?.number == 2)
    }

    @Test("進む前なら、まとめる方へ戻せる。進んだ後は戻せない")
    func regroup() async {
        let documents = documents([("a.pdf", Self.receipt), ("b.pdf", Self.invoice)])
        await documents.load()
        documents.shown = documents.entries[1].id
        documents.group(.separate)
        #expect(documents.shownEntry?.name == "a.pdf")
        documents.group(.together)
        #expect(documents.documents?.count == 2)

        documents.group(.separate)
        #expect(documents.advance())
        #expect(!documents.canRegroup)
        documents.group(.together)
        #expect(documents.documents?.map(\.name) == ["請求書_b.pdf"])
    }

    @Test("書類が 1 つなら、分け方は選べない。外して 1 つになったときも同じ")
    func single() async {
        let documents = documents([("a.pdf", Self.receipt), ("b.pdf", Self.invoice)])
        documents.remove(documents.entries[0].id)
        #expect(!documents.canRegroup)
        documents.group(.separate)
        #expect(documents.position == nil)
    }

    @Test("1 枚ずつの間は、書類を外せない")
    func removeWhileSeparate() async {
        let documents = documents([("a.pdf", Self.receipt), ("b.pdf", Self.invoice)])
        documents.group(.separate)
        documents.remove(documents.entries[0].id)
        #expect(documents.entries.count == 2)
    }

    @Test("読めない書類は、飛ばして次へ進める。後ろに読めない書類があっても、今の書類で作れる")
    func skipFailure() async {
        let documents = DocumentImport(["a.pdf", "無い.pdf", "c.pdf"].map { URL(filePath: "/架空/\($0)") }) {
            url in
            guard url.lastPathComponent != "無い.pdf" else { throw DocumentProblem.missing }
            let document = SourceDocument(
                source: url, digest: SHA256.hash(data: Data()), name: url.lastPathComponent, isMovable: true)
            return (document, Data())
        }
        await documents.load()
        #expect(documents.documents == nil)
        documents.group(.separate)
        #expect(!documents.hasFailure)
        #expect(documents.documents?.map(\.name) == ["a.pdf"])
        #expect(documents.advance())
        #expect(documents.hasFailure)
        #expect(documents.documents == nil)
        #expect(documents.advance())
        #expect(!documents.hasFailure)
        #expect(documents.documents?.map(\.name) == ["c.pdf"])
    }

    @Test("1 枚ずつのとき、件名の案は見せている書類の分だけを、進むたびに頼む")
    func suggestCurrent() async throws {
        let asked = Asked()
        let documents = documents([("a.pdf", Self.invoice), ("b.pdf", Self.receipt)]) { text in
            await asked.add(text.lines[0])
            return text.lines[0] + "の件名"
        }
        documents.group(.separate)
        await documents.load()
        #expect(documents.proposal.title == "請求書の件名")
        #expect(await asked.titles == ["請求書"])

        #expect(documents.advance())
        try await wait { documents.proposal.title == "領収書の件名" }
        #expect(await asked.titles == ["請求書", "領収書"])
    }

    @Test("後ろの書類の取得が止まっていても、今の書類の件名は待たせない")
    func suggestWithoutWaiting() async throws {
        let gate = DispatchSemaphore(value: 0)
        let stuck = (1...4).map { "止まる\($0).pdf" }
        let documents = documents(
            [("a.pdf", Self.invoice)] + stuck.map { ($0, "") },
            gates: Dictionary(uniqueKeysWithValues: stuck.map { ($0, gate) })
        ) { _ in "机" }
        documents.group(.separate)
        let loading = Task { await documents.load() }
        defer { for _ in stuck { gate.signal() } }
        try await wait { documents.proposal.title == "机" && !documents.isReading }
        #expect(documents.documents?.map(\.name) == ["請求書_a.pdf"])
        loading.cancel()
    }

    @Test("画面を閉じたら、残りの書類は読まない")
    func stopReading() async throws {
        let gate = DispatchSemaphore(value: 0)
        let names = (1...6).map { "\($0).pdf" }
        let documents = documents(
            names.map { ($0, Self.invoice) },
            gates: Dictionary(uniqueKeysWithValues: names.map { ($0, gate) }))
        let loading = Task { await documents.load() }
        // 同時に読むのは 4 つまでなので、そこで止まる
        try await Task.sleep(for: .milliseconds(100))
        loading.cancel()
        for _ in names { gate.signal() }
        await loading.value
        let loaded = documents.entries.filter { if case .ready = $0.state { true } else { false } }
        #expect(loaded.count <= 4)
    }
}
