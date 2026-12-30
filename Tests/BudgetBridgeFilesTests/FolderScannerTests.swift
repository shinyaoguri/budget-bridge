import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridgeFiles

/// 本物のフォルダを一時的に作って読む
@Suite final class FolderScannerTests {
    private let root: URL
    private let manager = FileManager.default

    init() throws {
        root = manager.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)/研究費")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit { try? FileManager.default.removeItem(at: root.deletingLastPathComponent()) }

    @discardableResult
    private func folder(_ path: String) throws -> URL {
        let url = root.appending(path: path)
        try manager.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func file(_ path: String) throws {
        try Data().write(to: root.appending(path: path))
    }

    private func ledger() throws -> Ledger {
        try FolderScanner.scan(root, fetching: false).ledger
    }

    @Test("本物のフォルダから残額が出る", arguments: [true, false])
    func balance(fetching: Bool) throws {
        try folder("2026年度/科研費A_120万円/10_検討中/本棚_5000円")
        try folder("2026年度/科研費A_120万円/20_発注済/2026-12-22_Acme フィラメント_12800円")
        try folder("2026年度/科研費A_120万円/80_完了/Acme 部品_15000円+500円")
        try folder("2026年度/科研費A_120万円/出張/20_申請済/宿_約30000円")
        try folder("2026年度/科研費A_120万円/出張/80_精算済")

        let scan = try FolderScanner.scan(root, fetching: fetching)
        let ledger = scan.ledger
        let budget = try #require(ledger.budgets.first)
        let balance = try #require(ledger.balance(of: budget))
        #expect(balance.deducted == 63_300)
        #expect(balance.remaining == 1_136_700)
        #expect(!balance.isIncomplete)
        #expect(ledger.unread.isEmpty)
        for item in ledger.budgets.flatMap(\.cases) {
            let url = try #require(scan.urls[item.path])
            #expect(manager.fileExists(atPath: url.path))
        }
    }

    @Test("権限の無いフォルダは未取得になり、残額は不完全になる")
    func unreadable() throws {
        let locked = try folder("科研費A_10万円/20_発注済")
        try folder("科研費A_10万円/20_発注済/Acme 電球_500円")
        try folder("科研費A_10万円/80_完了")
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        let ledger = try ledger()
        #expect(ledger.unread == [FolderPath(["科研費A_10万円", "20_発注済"])])
        #expect(ledger.balance(of: ledger.budgets[0])?.isIncomplete == true)
    }

    @Test("予算のフォルダとルートのメモを読む。案件やまとまりのメモは読まない", arguments: [true, false])
    func budgetMemos(fetching: Bool) throws {
        let write = { (path: String, data: Data) in try data.write(to: self.root.appending(path: path)) }
        for name in ["あり_1円", "無し_1円", "読めない_1円", "権限なし_1円"] {
            try folder("2026年度/\(name)/20_発注済/電球_500円")
            try folder("2026年度/\(name)/80_完了")
        }
        try write("メモ.txt", Data("旅費の色: #2C8EFE".utf8))
        try write("2026年度/メモ.txt", Data("まとまり".utf8))
        try write("2026年度/あり_1円/メモ.txt", Data("終了: 2027-01-31".utf8))
        try write("2026年度/無し_1円/20_発注済/電球_500円/メモ.txt", Data("案件".utf8))
        try write("2026年度/読めない_1円/メモ.txt", Data([0x8F, 0x49, 0x97, 0xB9]))
        try write("2026年度/権限なし_1円/メモ.txt", Data("終了: 2027-01-31".utf8))
        let locked = root.appending(path: "2026年度/権限なし_1円/メモ.txt")
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)

        let scan = try FolderScanner.scan(root, fetching: fetching)
        #expect(
            scan.ledger.budgetMemos == [
                FolderPath(["2026年度", "あり_1円"]): .text("終了: 2027-01-31"),
                FolderPath(["2026年度", "読めない_1円"]): .unsupported,
                FolderPath(["2026年度", "権限なし_1円"]): .unread,
            ])
        #expect(scan.ledger.rootMemo == .text("旅費の色: #2C8EFE"))
        // 残額には関わらない
        let ledger = scan.ledger
        #expect(ledger.budgets.allSatisfy { ledger.balance(of: $0)?.isIncomplete == false })
    }

    @Test("ルートを読めなければ、空の結果ではなくエラーになる")
    func missingRoot() {
        #expect(throws: (any Error).self) {
            try FolderScanner.scan(self.root.appending(path: "無い"), fetching: true)
        }
    }

    @Test("案件の中は、すぐ下のフォルダの名前だけを使う", arguments: [true, false])
    func caseContents(fetching: Bool) throws {
        try folder("科研費A_10万円/20_発注済/Acme 電球_500円/控え/2026-12-22_机_900円")
        try file("科研費A_10万円/20_発注済/Acme 電球_500円/請求書_500円.pdf")
        try folder("科研費A_10万円/80_完了")
        let scan = try FolderScanner.scan(root, fetching: fetching)
        #expect(
            !scan.urls.keys.contains { $0.name?.contains("机") == true || $0.name?.contains("請求書") == true })
        #expect(scan.ledger.unread.isEmpty)
        #expect(scan.ledger.reviews.isEmpty)
    }

    @Test("同じ名前の案件がある所へ mv して、中に入った案件を知らせる", arguments: [true, false])
    func caseInsideCase(fetching: Bool) throws {
        let name = "A4:B5 用紙_500円"
        let source = try folder("科研費A_10万円/20_発注済/\(name)")
        let destination = try folder("科研費A_10万円/80_完了/\(name)")
        let move = try Process.run(URL(filePath: "/bin/mv"), arguments: [source.path, destination.path])
        move.waitUntilExit()
        #expect(move.terminationStatus == 0)

        let scan = try FolderScanner.scan(root, fetching: fetching)
        let shown = "A4/B5 用紙_500円"
        let path = FolderPath(["科研費A_10万円", "80_完了", shown, shown])
        #expect(scan.ledger.reviews.map(\.path) == [path])
        #expect(scan.ledger.reviews.map(\.reason) == [.caseInsideCase])
        #expect(scan.ledger.balance(of: scan.ledger.budgets[0])?.isIncomplete == true)
        // 「Finder で表示」と「対象外にする」が、その場所を使う
        #expect(manager.fileExists(atPath: try #require(scan.urls[path]).path))
    }

    @Test("案件の中を読めないか、リンクなら、読めていないとは言わない")
    func unreadableCase() throws {
        let locked = try folder("科研費A_10万円/20_発注済/Acme 電球_500円")
        try folder("科研費A_10万円/20_発注済/Acme 電球_500円/Acme 電球_500円")
        try folder("科研費A_10万円/80_完了")
        let elsewhere = try folder("_別の場所/Acme 机_900円").deletingLastPathComponent()
        try manager.createSymbolicLink(
            at: root.appending(path: "科研費A_10万円/20_発注済/Acme 机_300円"), withDestinationURL: elsewhere)
        try manager.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }

        let ledger = try ledger()
        #expect(ledger.budgets[0].cases.count == 2)
        #expect(ledger.unread.isEmpty)
        #expect(ledger.reviews.isEmpty)
        #expect(ledger.balance(of: ledger.budgets[0])?.isIncomplete == false)
    }

    @Test("番号を付け忘れた段階を、中の書類から見つける")
    func stageWithoutNumber() throws {
        try folder("2026年度/科研費A_10万円/出張/80_精算済")
        try folder("2026年度/科研費A_10万円/出張/20_申請済")
        try folder("2026年度/科研費A_10万円/出張/受取済/宿")
        try file("2026年度/科研費A_10万円/出張/受取済/宿/領収書.pdf")
        #expect(try ledger().reviews.map(\.reason) == [.stageWithoutNumber])
    }

    @Test("リンクの先はたどらない。リンクされた段階は未取得にする")
    func symbolicLinks() throws {
        try folder("科研費A_10万円/20_発注済")
        try folder("科研費A_10万円/80_完了")
        let elsewhere = try folder("別の場所/Acme 電球_500円").deletingLastPathComponent()
        for name in ["30_受取済", "資料"] {
            try manager.createSymbolicLink(
                at: root.appending(path: "科研費A_10万円/\(name)"), withDestinationURL: elsewhere)
        }
        // 自分の上を指すリンクがあっても終わる
        try manager.createSymbolicLink(at: root.appending(path: "輪"), withDestinationURL: root)

        let ledger = try ledger()
        #expect(ledger.unread == [FolderPath(["科研費A_10万円", "30_受取済"])])
        #expect(ledger.others.contains(FolderPath(["科研費A_10万円", "資料"])))
        #expect(ledger.budgets.count == 1)
    }

    @Test("パッケージと隠しファイルは案件にしない")
    func packages() throws {
        try folder("科研費A_10万円/20_発注済/見積.app")
        try folder("科研費A_10万円/20_発注済/.隠し")
        try folder("科研費A_10万円/80_完了")
        #expect(try ledger().budgets[0].cases.isEmpty)
    }

    @Test("ディスク上の : を、Finder と同じ / に直す")
    func slash() throws {
        try folder("科研費A_10万円/20_発注済/A4:B5 用紙_500円")
        try folder("科研費A_10万円/80_完了")
        #expect(try ledger().budgets[0].cases.map(\.name.title) == ["A4/B5 用紙"])
    }

    @Test("案件の中の書類とフォルダを 1 階層だけ返す")
    func files() throws {
        let item = try folder("科研費A_10万円/20_発注済/Acme 電球_500円")
        try folder("科研費A_10万円/20_発注済/Acme 電球_500円/控え/古い")
        try file("科研費A_10万円/20_発注済/Acme 電球_500円/請求書.pdf")
        let files = try FolderScanner.files(in: item)
        #expect(Set(files.map(\.name)) == ["控え", "請求書.pdf"])
        #expect(files.filter(\.isFolder).map(\.name) == ["控え"])
    }

    @Test("案件の中の PDF だけを、一覧と同じ順に、中のフォルダの分も返す。対象外とリンクの先は見ない")
    func pdfs() throws {
        let item = try folder("科研費A_10万円/20_発注済/Acme 電球_500円")
        try folder("別の場所")
        try file("別の場所/よそ.pdf")
        for name in ["10_納品書.PDF", "2_請求書.pdf", "メモ.txt", "写真.jpg"] {
            try file("科研費A_10万円/20_発注済/Acme 電球_500円/\(name)")
        }
        for name in ["5_見積", "_古い", "名前だけ.pdf"] {
            try folder("科研費A_10万円/20_発注済/Acme 電球_500円/\(name)")
            try file("科研費A_10万円/20_発注済/Acme 電球_500円/\(name)/a.pdf")
        }
        try manager.createSymbolicLink(
            at: item.appending(path: "リンク"), withDestinationURL: root.appending(path: "別の場所"))
        let found = try FolderScanner.pdfs(in: item)
        #expect(found.map(\.name) == ["2_請求書.pdf", "5_見積/a.pdf", "10_納品書.PDF", "名前だけ.pdf/a.pdf"])
        for file in found { #expect(manager.fileExists(atPath: file.url.path)) }
    }

    @Test(
        "値を読めるのは PDF と写真。フォルダとほかの形は除く",
        arguments: [
            ("a.PDF", false, true), ("a.jpg", false, true), ("a.HEIC", false, true), ("a.png", false, true),
            ("a.tiff", false, true), ("メモ.txt", false, false), ("a.docx", false, false), ("a", false, false),
            ("a.jpg", true, false),
        ])
    func isReadable(name: String, isFolder: Bool, expected: Bool) {
        #expect(
            CaseFile(url: URL(filePath: "/架空/\(name)"), name: name, isFolder: isFolder).isReadable == expected
        )
    }

    @Test("読んでも、中身も更新日時も変わらない")
    func readOnly() throws {
        try folder("科研費A_10万円/20_発注済/Acme 電球_500円")
        try folder("科研費A_10万円/80_完了")
        func snapshot() throws -> [String: Date] {
            var found: [String: Date] = [:]
            for path in try manager.subpathsOfDirectory(atPath: root.path) {
                let attributes = try manager.attributesOfItem(atPath: root.appending(path: path).path)
                found[path] = attributes[.modificationDate] as? Date
            }
            return found
        }
        let before = try snapshot()
        _ = try FolderScanner.scan(root, fetching: true)
        #expect(try snapshot() == before)
    }
}
