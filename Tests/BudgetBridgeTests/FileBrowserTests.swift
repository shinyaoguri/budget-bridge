import Foundation
import Synchronization
import Testing

@testable import BudgetBridge
@testable import BudgetBridgeFiles

/// 「中の書類」で選ぶことと、クイックルックに出すための取得。テストではパネルを出さない
@MainActor @Suite struct FileBrowserTests {
    nonisolated private static func file(_ name: String, in folder: String = "電球_500円") -> CaseFile {
        CaseFile(url: URL(filePath: "/ダミー/\(folder)/\(name)"), name: name, isFolder: false)
    }

    private static let files = ["1.pdf", "2.jpg", "3.pdf"].map { file($0) }

    private func wait(until condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("前後の書類へ移る。端では動かず、選んでいなければ、その向きの端から始める")
    func moves() {
        let browser = FileBrowser(fetch: { _ in }, isPreviewing: { false })
        browser.move(by: 1)
        #expect(browser.selection == nil)
        browser.follow(Self.files)
        browser.move(by: -1)
        #expect(browser.selection == "3.pdf")
        browser.move(by: 1)
        #expect(browser.selection == "3.pdf")
        browser.select(Self.files[1])
        browser.move(by: -1)
        browser.move(by: -1)
        #expect(browser.selection == "1.pdf")
    }

    @Test("手元に届くまでは場所を渡さない。クイックルックを出していない間は、選んでも取得しない")
    func waitsForFetch() async throws {
        let gate = DispatchSemaphore(value: 0)
        let fetched = Mutex<[String]>([])
        var isPreviewing = false
        let browser = FileBrowser(
            fetch: { url in
                fetched.withLock { $0.append(url.lastPathComponent) }
                gate.wait()
            }, isPreviewing: { isPreviewing })
        #expect(!browser.prepare())
        browser.follow(Self.files)
        browser.select(Self.files[1])
        #expect(browser.prepare())
        isPreviewing = true
        #expect(browser.preview == PreviewedFile(name: "2.jpg", url: nil))
        // 待っている間に読み直しても、重ねて取得しない
        browser.follow(Self.files)
        gate.signal()
        try await wait { browser.preview?.url != nil }
        #expect(browser.preview?.url == Self.files[1].url)

        // 出している間は、移った先も取得する
        browser.move(by: 1)
        gate.signal()
        try await wait { browser.preview?.url == Self.files[2].url }
        isPreviewing = false
        browser.select(Self.files[0])
        #expect(browser.preview == PreviewedFile(name: "1.pdf", url: nil))
        // 始めてしまった取得が、記録に残るまで待つ
        try await Task.sleep(for: .milliseconds(200))
        #expect(fetched.withLock { $0 } == ["2.jpg", "3.pdf"])
    }

    @Test("選んでいなければ先頭を出す")
    func startsAtFirst() {
        let browser = FileBrowser(fetch: { _ in }, isPreviewing: { false })
        browser.follow(Self.files)
        #expect(browser.prepare())
        #expect(browser.selection == "1.pdf")
    }

    @Test("取得できなければ理由を出し、待たせ続けない。もう一度出すと、取得し直す")
    func fails() async throws {
        let isOffline = Mutex(true)
        let browser = FileBrowser(
            fetch: { _ in if isOffline.withLock({ $0 }) { throw DocumentProblem.notDownloaded } },
            isPreviewing: { true })
        browser.follow(Self.files)
        browser.select(Self.files[0])
        try await wait { browser.problem != nil }
        #expect(browser.problem == "「1.pdf」を取得できません。接続を確かめてください")
        #expect(browser.preview?.url == Self.files[0].url)
        browser.select(Self.files[1])
        try await wait { browser.problem?.contains("2.jpg") == true }

        isOffline.withLock { $0 = false }
        browser.select(Self.files[0])
        #expect(browser.problem == nil)
        try await wait { browser.preview?.url != nil }
        #expect(browser.problem == nil)
    }

    @Test("取引が動いても同じ名前の書類を選んだままにし、無くなったら選ばない")
    func follows() {
        let browser = FileBrowser(fetch: { _ in }, isPreviewing: { false })
        browser.follow(Self.files)
        browser.select(Self.files[1])
        browser.follow([Self.file("2.jpg", in: "電球_600円")])
        #expect(browser.selection == "2.jpg")
        browser.follow([Self.files[0]])
        #expect(browser.selection == nil)
        #expect(browser.preview == nil)
    }
}
