import BudgetBridgeCore
import Foundation
import Testing

@testable import BudgetBridge

/// 案件のフォルダを Finder で開く。テストでは Finder を呼ばない
@MainActor @Suite final class OpenFolderTests {
    private let root: URL
    private static let bulb = FolderPath(["科研費A_10万円", "10_検討中", "電球_500円"])

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in ["科研費A_10万円/10_検討中/電球_500円", "科研費A_10万円/20_完了"] {
            try FileManager.default.createDirectory(
                at: root.appending(path: path), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func open() async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "OpenFolderTests-\(UUID().uuidString)"))
        let store = LedgerStore(defaults: defaults)
        await store.choose(root)
        return store
    }

    @Test("段階のフォルダではなく、案件のフォルダそのものを開く")
    func opensCaseFolder() async throws {
        let store = try await open()
        var opened: [String] = []
        store.openFolder(of: Self.bulb) {
            opened.append($0.lastPathComponent)
            return true
        }
        #expect(opened == ["電球_500円"])
        #expect(store.problem == nil)
    }

    @Test("Finder が開けなければ、理由を出す")
    func reportsFailure() async throws {
        let store = try await open()
        store.openFolder(of: Self.bulb) { _ in false }
        #expect(store.problem?.contains("「電球_500円」を Finder で開けません") == true)
    }

    @Test("場所の分からない案件は、何も開かずに理由を出す")
    func unknownCase() async throws {
        let store = try await open()
        var opened = 0
        store.openFolder(of: FolderPath(["科研費A_10万円", "10_検討中", "無い案件"])) { _ in
            opened += 1
            return true
        }
        #expect(opened == 0)
        #expect(store.problem?.contains("「無い案件」") == true)
    }
}
