import Foundation
import Testing

@testable import BudgetBridgeCore

/// Gmail からの取り込み (gmail-import/Code.js) とアプリが、名前を同じに読むか。例はスクリプトのテストと共用する。
@Suite struct GmailImportNameTests {
    private struct Title: Decodable {
        let title: String
    }

    private struct Budget: Decodable {
        let folder: String
        let name: String
        let hasAmount: Bool
    }

    private struct StageFolder: Decodable {
        let folder: String
        let isStage: Bool
    }

    private func samples<Sample: Decodable>(_ file: String) throws -> [Sample] {
        let url = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../gmail-import/tests/\(file)")
        let samples = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: url))
        #expect(!samples.isEmpty)
        return samples
    }

    /// 金額や日付と読まれると、人が確かめていない値が残額に入りうる
    @Test func 案件の名前を件名だけの名前として読む() throws {
        let samples: [Title] = try samples("titles.json")
        // 同じ名前があると、後ろに番号が付く
        for name in samples.flatMap({ [$0.title, "\($0.title) 2"] }) {
            let reading = CaseName.read(name)
            #expect(reading.issues.isEmpty, "\(name)")
            #expect(reading.name == CaseName(title: name), "\(name)")
            #expect(reading.name.folderName == name, "\(name)")
        }
    }

    /// 違って読むと、アプリの先頭の段階でない場所に入る
    @Test func 同じフォルダを段階とみなす() throws {
        let samples: [StageFolder] = try samples("stages.json")
        for sample in samples {
            #expect((Stage(folderName: sample.folder) != nil) == sample.isStage, "\(sample.folder)")
        }
    }

    /// 違って読むと、ラベルの名前がアプリに出る予算の名前と合わない
    @Test func 予算の名前から同じように金額を除く() throws {
        let samples: [Budget] = try samples("budgets.json")
        for sample in samples {
            let name = BudgetName(folderName: sample.folder)
            #expect(name.name == sample.name, "\(sample.folder)")
            #expect((name.amount != nil) == sample.hasAmount, "\(sample.folder)")
        }
    }
}
