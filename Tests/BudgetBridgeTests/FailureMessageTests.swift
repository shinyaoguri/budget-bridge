import BudgetBridgeFiles
import Foundation
import Testing

@testable import BudgetBridge

/// フォルダを変えられなかったときの文と、操作の名前。`FailureMessages.txt` に全部の組み合わせを書いておく
@Suite struct FailureMessageTests {
    private static let errors: [(name: String, error: FolderWriteError)] = [
        ("nameTaken", .nameTaken), ("sourceMissing", .sourceMissing),
        ("destinationMissing", .destinationMissing), ("notPermitted", .notPermitted),
        ("notDownloaded", .notDownloaded), ("nameTooLong", .nameTooLong), ("notEmpty", .notEmpty),
        ("document.changed", .document(name: "a:b.pdf", .changed)),
        ("document.missing", .document(name: "a:b.pdf", .missing)),
        ("originalPlaceTaken", .originalPlaceTaken(name: "a:b.pdf")),
        ("originalPlaceMissing", .originalPlaceMissing(name: "a:b.pdf")),
        ("alreadyInside.same", .alreadyInside(name: "a.pdf", existing: "a.pdf")),
        ("alreadyInside.other", .alreadyInside(name: "a.pdf", existing: "b.pdf")),
        ("memoChanged", .memoChanged), ("leftHalfway", .leftHalfway), ("other", .other("理由")),
    ]

    @Test("文を変えたら、表も変える。操作を足したら、表にも足す")
    func messages() throws {
        let found = FolderChange.Operation.allCases.map { operation in
            (["[\(operation)] \(operation.undoName) / \(operation.reportName)"]
                + Self.errors.map { "\($0.name): \($0.error.message(for: operation))" })
                .joined(separator: "\n")
        }.joined(separator: "\n\n")
        let table = URL(filePath: #filePath).deletingLastPathComponent()
            .appending(path: "FailureMessages.txt")
        let expected = try String(contentsOf: table, encoding: .utf8)
        let changes = found.components(separatedBy: "\n")
            .difference(from: expected.components(separatedBy: "\n").dropLast())
        #expect(changes.isEmpty, "\(changes.map { "\($0)" }.joined(separator: "\n"))")
    }
}
