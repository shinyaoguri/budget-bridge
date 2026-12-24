import AppKit
import BudgetBridgeCore
import SwiftUI
import Testing

@testable import BudgetBridge

/// 一時的に作った本物のフォルダで、詳細の予算と段階の欄を選ぶ
@MainActor @Suite final class PlacementPickersTests {
    private let root: URL
    private static let bulb = FolderPath(["2026年度", "科研費A_10万円", "10_検討中", "電球_500円"])
    private var menus: [NSMenu] = []

    init() throws {
        root = FileManager.default.temporaryDirectory.appending(path: "BudgetBridge-\(UUID().uuidString)")
        for path in [
            "2026年度/科研費A_10万円/10_検討中/電球_500円", "2026年度/科研費A_10万円/20a_発注済",
            "2026年度/科研費A_10万円/20b_立替", "2026年度/科研費A_10万円/30_完了",
            "2025年度/科研費A_10万円/10_検討中", "2026年度/寄附金B_20万円/10_発注済",
        ] {
            try FileManager.default.createDirectory(
                at: root.appending(path: path), withIntermediateDirectories: true)
        }
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    private func open() async throws -> LedgerStore {
        let defaults = try #require(UserDefaults(suiteName: "PlacementPickersTests-\(UUID().uuidString)"))
        let store = LedgerStore(defaults: defaults)
        await store.choose(root)
        store.selectedCase = Self.bulb
        return store
    }

    /// 今の案件の欄。画面の部品の作りは macOS の版で変わるので、メニューとして組み立てて中身を見る
    private func options(_ picker: String, _ store: LedgerStore) throws -> [NSMenuItem] {
        let card = try #require(store.edit?.card)
        let menu = NSHostingMenu(rootView: PlacementPickers(card: card).environment(store))
        menu.update()
        let options = try #require(menu.items.first { $0.title == picker }?.submenu)
        options.update()
        // 項目は、属するメニューが無くなると動かない
        menus.append(menu)
        return options.items
    }

    private func chosen(_ picker: String, _ store: LedgerStore) throws -> [String] {
        try options(picker, store).filter { $0.state == .on }.map(\.title)
    }

    private func choose(_ title: String, in picker: String, _ store: LedgerStore) throws {
        let item = try #require(try options(picker, store).first { $0.title == title })
        // `performActionForItem` は、アプリとして動いていないテストでは何もしない
        #expect(NSApplication.shared.sendAction(try #require(item.action), to: item.target, from: item))
    }

    private func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: root.appending(path: path).path)
    }

    private func wait(until condition: () throws -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(30)
        while try !condition() {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test("今の予算と段階に印が付き、段階を選ぶとフォルダが移って、印も付いていく")
    func chooseStage() async throws {
        let store = try await open()
        #expect(try chosen("予算", store) == ["2026年度 / 科研費A"])
        #expect(try chosen("段階", store) == ["検討中"])
        #expect(try options("段階", store).map(\.title) == ["検討中", "発注済", "立替", "完了"])

        try choose("立替", in: "段階", store)
        try await wait { try chosen("段階", store) == ["立替"] }
        #expect(exists("2026年度/科研費A_10万円/20b_立替/電球_500円"))
        #expect(store.problem == nil)
    }

    @Test("予算を選ぶと、同じ段階のまま移る。その段階が無ければ、理由を出して元の値のまま残る")
    func chooseBudget() async throws {
        let store = try await open()
        try choose("2026年度 / 寄附金B", in: "予算", store)
        try await wait { store.problem != nil }
        #expect(store.problem == MoveProblem.noStage(budget: "寄附金B", stage: "検討中").message)
        #expect(exists("2026年度/科研費A_10万円/10_検討中/電球_500円"))
        #expect(try chosen("予算", store) == ["2026年度 / 科研費A"])

        try choose("2025年度 / 科研費A", in: "予算", store)
        try await wait { try chosen("予算", store) == ["2025年度 / 科研費A"] }
        #expect(exists("2025年度/科研費A_10万円/10_検討中/電球_500円"))
        #expect(store.problem == nil)
    }
}
