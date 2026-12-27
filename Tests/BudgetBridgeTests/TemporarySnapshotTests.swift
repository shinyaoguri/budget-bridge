import AppKit
import BudgetBridgeCore
import BudgetBridgeFiles
import SwiftUI
import Testing

@testable import BudgetBridge

/// 画面の見た目を確かめるための一時的なもの。確かめたら消す
@MainActor @Suite struct TemporarySnapshotTests {
    @Test func snapshot() async throws {
        let tree = FolderNode.folder(
            "研究費",
            [
                .folder(
                    "2026年度",
                    [
                        .folder(
                            "科研費A_10万円",
                            [
                                .folder("10_(未整理)", [.folder("2026-12-20_領収書のお知らせ_300円_#展示")]),
                                .folder(
                                    "20_発注済", [.folder("2026-12-01_電球_500円"), .folder("2026-11-02_机_12800円")]),
                            ])
                    ])
            ])
        let store = LedgerStore(
            root: URL(filePath: "/ダミー/研究費"), defaults: TemporaryDefaults(),
            scan: { _, _ in FolderScan(ledger: Ledger.read(root: tree), urls: [:]) })
        await store.refresh()
        let ledger = try #require(store.ledger)
        for isChosen in [false, true] {
            var merge = CaseMerge(try #require(ledger.cards.first), in: ledger)
            if isChosen { merge.target = merge.candidates.first?.id }
            let view = NSHostingView(
                rootView: MergeCaseView(merge: merge).environment(store).background(.background))
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 560, height: 620), styleMask: [.titled],
                backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.orderFront(nil)
            try await Task.sleep(for: .seconds(2))
            view.layoutSubtreeIfNeeded()
            let image = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            let png = try #require(image.representation(using: .png, properties: [:]))
            print("PNG\(isChosen ? 1 : 0):\(png.base64EncodedString()):END")
            window.close()
        }
    }
}
