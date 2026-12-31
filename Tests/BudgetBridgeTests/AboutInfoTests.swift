import Foundation
import Testing

@testable import BudgetBridge

@Suite struct AboutInfoTests {
    @Test("版と著作権を Info.plist から読み、著作権の名前だけを開発者のページへのリンクにする")
    func infoPlist() {
        let info = AboutInfo(
            info: ["CFBundleShortVersionString": "0.3.0", "NSHumanReadableCopyright": "© 2026 shinyaoguri"])
        #expect(info.version == "0.3.0")
        #expect(String(info.copyright.characters) == "© 2026 shinyaoguri")
        let links = info.copyright.runs.compactMap { run in
            run.link.map { (String(info.copyright[run.range].characters), $0) }
        }
        #expect(links.map(\.0) == ["shinyaoguri"])
        #expect(links.map(\.1) == [URL(string: "https://github.com/shinyaoguri")!])
    }

    @Test("値が無ければ、版は 0.0.0、著作権は空にする")
    func missing() {
        let info = AboutInfo(info: [:])
        #expect(info.version == "0.0.0")
        #expect(info.copyright.characters.isEmpty)
    }

    @Test("アプリの Info.plist の著作権に、開発者の名前が入っている")
    func bundledCopyright() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../Resources/Info.plist").standardizedFileURL
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: file), format: nil)
        let info = AboutInfo(info: try #require(plist as? [String: Any]))
        #expect(info.copyright.runs.contains { $0.link == AboutInfo.developer.url })
    }

    @Test("「開発を応援する」の行き先は、リポジトリの「Sponsor」ボタンと同じ")
    func supportPage() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../.github/FUNDING.yml").standardizedFileURL
        let accounts = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
            .filter { $0.hasPrefix("github: ") }.map { $0.dropFirst("github: ".count) }
        let pages = accounts.map { "https://github.com/sponsors/\($0)" }
        #expect(pages == [AboutInfo.supportURL.absoluteString])
    }
}
