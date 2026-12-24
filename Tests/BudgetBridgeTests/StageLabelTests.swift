import AppKit
import SwiftUI
import Testing

@testable import BudgetBridge

@MainActor @Suite struct StageLabelTests {
    private func item(branch: Character?) throws -> NSMenuItem {
        let menu = NSHostingMenu(
            rootView: Button {
            } label: {
                StageLabel(name: "発注済", branch: branch)
            })
        menu.update()
        return try #require(menu.items.first)
    }

    @Test("メニューの中でも、枝の印を隠さない")
    func markInMenu() throws {
        let item = try item(branch: "b")
        #expect(item.title == "発注済")
        #expect(item.image != nil)
        // macOS 27 からは、頼まない限りメニューの画像を隠す。前の版には、この設定が無い
        if item.responds(to: Selector(("preferredImageVisibility"))) {
            #expect(item.value(forKey: "preferredImageVisibility") as? Int == 1)
        }
    }

    @Test("共通の段階には印を付けない")
    func commonStage() throws { #expect(try item(branch: nil).image == nil) }

    @Test("どの英字にも、記号の絵柄がある")
    func symbols() {
        for code in UInt8(ascii: "a")...UInt8(ascii: "z") {
            let symbol = BranchMark.symbol(of: Character(UnicodeScalar(code)))
            #expect(NSImage(systemSymbolName: symbol, accessibilityDescription: nil) != nil)
        }
    }
}
