import Foundation
import Testing

@testable import BudgetBridgeCore

@Suite struct ProblemReportTests {
    private static let home = URL(filePath: "/Users/someone", directoryHint: .isDirectory)

    private func report(
        version: String = "0.5.0", storage: ProblemReport.Storage = .googleDrive,
        format: LedgerFormat = .supported, ledger: Ledger? = Ledger(), failures: [ProblemReport.Failure] = []
    ) -> ProblemReport {
        ProblemReport(
            version: version,
            system: OperatingSystemVersion(majorVersion: 26, minorVersion: 2, patchVersion: 0),
            storage: storage, format: format, ledger: ledger, failures: failures)
    }

    @Test("版・置き場所・形式・件数・失敗だけを並べる")
    func text() {
        let failure = ProblemReport.Failure("メモの保存", reason: "権限が無い")
        #expect(
            report(failures: [failure]).text == """
                BudgetBridge 0.5.0 / macOS 26.2.0
                保存場所: Google Drive
                フォルダの形式: 読み書きできる (アプリの番号 1)
                予算 0 / 案件 0 / 確認が必要 0 / 未取得 0
                最近の失敗 (新しい順):
                - メモの保存: 権限が無い
                """)
    }

    @Test("フォルダを選ぶ前や、新しい形式で読めないときも作れる")
    func withoutLedger() {
        let text = report(storage: .unselected, format: .newer(2), ledger: nil).text
        #expect(text.contains("保存場所: 選んでいない"))
        #expect(text.contains("フォルダの形式: 新しい番号 2"))
        #expect(text.contains("予算と案件: 読めていない"))
        #expect(text.hasSuffix("最近の失敗 (新しい順): なし"))
    }

    @Test("新しい 5 件だけを覚え、同じ失敗は 1 つにまとめて先頭へ移す")
    func remember() {
        let all: [ProblemReport.Failure] = [
            .init("1", reason: "a"), .init("2", reason: "a"), .init("3", reason: "a"),
            .init("4", reason: "a"),
            .init("5", reason: "a"), .init("6", reason: "a"),
        ]
        var failures: [ProblemReport.Failure] = []
        for failure in all { failures.remember(failure) }
        #expect(failures.map(\.text) == ["6: a", "5: a", "4: a", "3: a", "2: a"])
        failures.remember(all[2])
        #expect(failures.map(\.text) == ["3: a", "6: a", "5: a", "4: a", "2: a"])
    }

    @Test("エラーは、知っている領域の名前と番号だけにし、元のエラーもたどる")
    func codes() {
        let full = NSError(
            domain: NSPOSIXErrorDomain, code: 28, userInfo: [NSLocalizedDescriptionKey: "秘密の件名"])
        let cocoa = NSError(
            domain: NSCocoaErrorDomain, code: 640,
            userInfo: [NSFilePathErrorKey: "/秘密の件名", NSUnderlyingErrorKey: full])
        #expect(ErrorCodes(cocoa).text == "NSCocoaErrorDomain 640 ← NSPOSIXErrorDomain 28")
        #expect(ErrorCodes(NSError(domain: "秘密の件名", code: 3)).text == "ほかの領域 3")
        #expect(ErrorCodes(posix: ENOSPC).text == "NSPOSIXErrorDomain 28")
    }

    @Test("URL から、改行や記号を含めて元の診断情報に戻る")
    func url() throws {
        let report = report(version: "1+2&3=4#5 %20")
        let url = try #require(report.url)
        #expect(url.absoluteString.hasPrefix("https://github.com/shinyaoguri/budget-bridge/issues/new?"))
        // 受け取る側と同じく、`+` を空白として読む
        let query = try #require(URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery)
        let values = Dictionary(
            uniqueKeysWithValues: query.split(separator: "&").map { pair in
                let parts = pair.split(separator: "=", maxSplits: 1).map {
                    $0.replacing("+", with: " ").removingPercentEncoding ?? ""
                }
                return (parts[0], parts[1])
            })
        #expect(values == ["template": "bug.yml", "diagnostics": report.text])
    }

    @Test("URL が指すフォームと欄が、リポジトリにある")
    func template() throws {
        let form = URL(filePath: #filePath).deletingLastPathComponent().appending(
            path: "../../.github/ISSUE_TEMPLATE/\(ProblemReport.templateName)")
        let lines = try String(contentsOf: form, encoding: .utf8).split(separator: "\n")
        #expect(lines.contains("    id: \(ProblemReport.fieldID)"))
    }

    @Test(
        "置き場所の種類を、名前の一部が似ているだけのフォルダと取り違えない",
        arguments: [
            ("/Users/someone/Library/CloudStorage/GoogleDrive-a@example.com/My Drive/研究費", .googleDrive),
            ("/Users/someone/Library/CloudStorage/OneDrive-Example/研究費", .otherCloud),
            ("/Users/someone/Library/Mobile Documents/com~apple~CloudDocs/研究費", .iCloud),
            ("/Users/someone/Library/CloudStorage", .other), ("/Users/someone/GoogleDrive-研究費", .other),
            ("/Users/someone2/Library/CloudStorage/GoogleDrive-a@example.com", .other),
            ("/Volumes/研究費", .other),
        ] as [(String, ProblemReport.Storage)])
    func storage(path: String, expected: ProblemReport.Storage) {
        #expect(ProblemReport.Storage(root: URL(filePath: path), home: Self.home) == expected)
        #expect(ProblemReport.Storage(root: nil, home: Self.home) == .unselected)
    }
}
