import Foundation
import Testing

@testable import BudgetBridge

@Suite struct LicenseTests {
    private let site = URL(string: "https://example.com")!

    @Test("ライセンスの全文をファイルから読む")
    func load() throws {
        let file = FileManager.default.temporaryDirectory
            .appending(path: "BudgetBridge-license-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: file) }
        let text = "Copyright (c) 2015 見本.\n許諾の文"
        try text.write(to: file, atomically: true, encoding: .utf8)
        #expect(
            License(name: "見本", site: site, file: file) == License(name: "見本", site: site, text: text))
    }

    @Test("ファイルが無ければ、項目を出さない")
    func missing() {
        #expect(License(name: "見本", site: site, file: nil) == nil)
        #expect(License(name: "見本", site: site, file: URL(filePath: "/nonexistent/LICENSE.txt")) == nil)
    }
}
