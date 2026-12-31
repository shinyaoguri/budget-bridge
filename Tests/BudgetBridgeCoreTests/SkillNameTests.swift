import Foundation
import Testing

@testable import BudgetBridgeCore

/// スマホの AI 向けのスキル (plugins/budget-bridge/) が作る紛らわしい名前を、アプリも同じに読むか。
/// 例は scripts/tests/skill_test.py と共用する。
@Suite struct SkillNameTests {
    private struct Sample: Decodable {
        let title: String
        let yen: Int?
        let name: String
    }

    @Test func スキルが作った名前を同じ内容に読む() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "../../scripts/tests/skill-names.json")
        let samples = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: url))
        #expect(!samples.isEmpty)
        for sample in samples {
            let amount = sample.yen.flatMap { Amount(parts: [$0]) }
            let reading = CaseName.read(sample.name)
            #expect(reading.issues.isEmpty, "\(sample.name)")
            #expect(reading.name == CaseName(title: sample.title, amount: amount), "\(sample.name)")
        }
    }
}
