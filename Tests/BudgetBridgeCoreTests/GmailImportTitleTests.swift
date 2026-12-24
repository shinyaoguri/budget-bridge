import Foundation
import Testing

@testable import BudgetBridgeCore

/// Gmail からの取り込み (gmail-import/Code.js) が付ける名前を、件名だけの名前として読めるか。
///
/// 金額や日付と読まれると、人が確かめていない値が残額に入りうる。変換の例はスクリプトのテストと共用する。
@Suite struct GmailImportTitleTests {
    private struct Sample: Decodable {
        let title: String
    }

    @Test func 件名だけの名前として読む() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../gmail-import/tests/titles.json")
        let samples = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: file))
        #expect(!samples.isEmpty)
        // 同じ名前があると、後ろに番号が付く
        for name in samples.flatMap({ [$0.title, "\($0.title) 2"] }) {
            let reading = CaseName.read(name)
            #expect(reading.issues.isEmpty, "\(name)")
            #expect(reading.name == CaseName(title: name), "\(name)")
            #expect(reading.name.folderName == name, "\(name)")
        }
    }
}
