import AppKit
import BudgetBridgeCore
import BudgetBridgeFiles
@preconcurrency import QuickLookUI
import SwiftUI

/// 開いている案件の中の書類。Finder のように、選んでスペースキーを押すと中身を見られる
struct CaseFileList: View {
    @Environment(\.amounts) private var amounts
    let files: [CaseFile]
    @State private var browser = FileBrowser()
    @State private var panel = PreviewPanel()
    @State private var isFocused = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(files) { file in
                FileRow(
                    file: file, isSelected: browser.selection == file.name, isFocused: isFocused,
                    select: { select(file) },
                    preview: {
                        select(file)
                        panel.open()
                    })
            }
            if let problem = browser.problem {
                Text(amounts.hiding(in: problem)).font(.caption).foregroundStyle(.red).padding(.horizontal, 6)
            }
        }
        .background { PreviewKeys(panel: panel, preview: browser.preview, isFocused: $isFocused) }
        .onChange(of: files, initial: true) {
            panel.browser = browser
            browser.follow(files)
        }
    }

    private func select(_ file: CaseFile) {
        browser.select(file)
        panel.focus()
    }
}

private struct FileRow: View {
    @Environment(\.amounts) private var amounts
    let file: CaseFile
    let isSelected: Bool
    /// 一覧がキー入力を受けているか
    let isFocused: Bool
    let select: () -> Void
    let preview: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Label(name, systemImage: file.isFolder ? "folder" : "doc")
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
                .onTapGesture(count: 2, perform: open)
                // 続けて押すかを待たずに、すぐ選ぶ
                .simultaneousGesture(TapGesture().onEnded(select))
                .help("スペースキーで中身を見る。ダブルクリックすると、別のアプリで開く")
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction(.default, preview)
                .accessibilityAction(named: "開く", open)
            Button("「\(name)」をクイックルックで見る", systemImage: "eye", action: preview)
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
                .foregroundStyle(isEmphasized ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .help("ここで中身を見る (スペースキー)")
        }
        .foregroundStyle(isEmphasized ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(background, in: .rect(cornerRadius: Look.controlRadius))
        .contextMenu {
            Button("クイックルック", systemImage: "eye", action: preview)
            Button("開く", systemImage: "arrow.up.forward.app", action: open)
            Button("Finder で表示", systemImage: "folder") {
                NSWorkspace.shared.activateFileViewerSelecting([file.url])
            }
        }
    }

    private var name: String { amounts.hiding(in: file.name) }

    private var isEmphasized: Bool { isSelected && isFocused }

    private var background: Color {
        if isEmphasized { return Color(nsColor: .selectedContentBackgroundColor) }
        return isSelected ? Look.well : .clear
    }

    private func open() { NSWorkspace.shared.open(file.url) }
}

/// クイックルックのパネルに、選んでいる書類を渡す
///
/// SwiftUI の `quickLookPreview` は、まだ手元に無い書類の取得を待つ間に、読み込み中と出せない。
/// パネルは別のウィンドウで、ほかの操作を止めないので、`SheetPresenter` は通さない。
@MainActor final class PreviewPanel: NSObject {
    static var isOpen: Bool { QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().isVisible }

    weak var browser: FileBrowser?
    fileprivate weak var keys: KeyView?
    private var shown: PreviewedFile?

    func focus() { keys?.window?.makeFirstResponder(keys) }

    func open() {
        guard browser?.prepare() == true else { return }
        focus()
        QLPreviewPanel.shared().makeKeyAndOrderFront(nil)
    }

    func toggle() {
        if Self.isOpen { QLPreviewPanel.shared().orderOut(nil) } else { open() }
    }

    /// - Returns: 扱うキーだったか
    func handle(_ event: NSEvent) -> Bool {
        let modifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift]
        guard event.modifierFlags.isDisjoint(with: modifiers) else { return false }
        switch event.specialKey {
        case .upArrow: browser?.move(by: -1)
        case .downArrow: browser?.move(by: 1)
        default:
            guard event.charactersIgnoringModifiers == " " else { return false }
            // 押し続けると、開け閉めを繰り返す
            if !event.isARepeat { toggle() }
        }
        return true
    }

    fileprivate func take(_ panel: QLPreviewPanel) {
        panel.dataSource = self
        panel.delegate = self
    }

    fileprivate func show(_ file: PreviewedFile?) {
        guard file != shown else { return }
        shown = file
        guard isInControl, let panel = QLPreviewPanel.shared() else { return }
        panel.reloadData()
        panel.refreshCurrentPreviewItem()
    }

    /// 一覧が画面から消えるときに呼ぶ
    fileprivate func close() {
        guard isInControl, let panel = QLPreviewPanel.shared() else { return }
        panel.orderOut(nil)
        panel.dataSource = nil
        panel.delegate = nil
    }

    private var isInControl: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared().dataSource === self
    }
}

extension PreviewPanel: @preconcurrency QLPreviewPanelDataSource,
    @preconcurrency QLPreviewPanelDelegate
{
    func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int { shown == nil ? 0 : 1 }

    func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        shown.map(PreviewItem.init)
    }

    func previewPanel(_ panel: QLPreviewPanel!, handle event: NSEvent!) -> Bool {
        event.type == .keyDown && handle(event)
    }
}

private final class PreviewItem: NSObject, QLPreviewItem {
    let previewItemURL: URL!
    let previewItemTitle: String!

    init(_ file: PreviewedFile) {
        previewItemURL = file.url
        previewItemTitle = file.name
    }
}

/// 一覧の代わりにキー入力を受け、クイックルックのパネルを受け持つ
private struct PreviewKeys: NSViewRepresentable {
    let panel: PreviewPanel
    let preview: PreviewedFile?
    @Binding var isFocused: Bool

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView(panel: panel) { isFocused = $0 }
        panel.keys = view
        return view
    }

    func updateNSView(_ view: KeyView, context: Context) { panel.show(preview) }

    static func dismantleNSView(_ view: KeyView, coordinator: ()) { view.panel.close() }
}

private final class KeyView: NSView {
    let panel: PreviewPanel
    private let focusChanged: (Bool) -> Void

    init(panel: PreviewPanel, focusChanged: @escaping (Bool) -> Void) {
        self.panel = panel
        self.focusChanged = focusChanged
        super.init(frame: .zero)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override var acceptsFirstResponder: Bool { true }

    override func becomeFirstResponder() -> Bool {
        focusChanged(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        focusChanged(false)
        return true
    }

    /// 行を押せるように、マウスの操作は受けない
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func keyDown(with event: NSEvent) {
        if !panel.handle(event) { super.keyDown(with: event) }
    }

    nonisolated override func acceptsPreviewPanelControl(_ panel: QLPreviewPanel!) -> Bool { true }

    nonisolated override func beginPreviewPanelControl(_ panel: QLPreviewPanel!) {
        MainActor.assumeIsolated { self.panel.take(panel) }
    }

    /// 片付けるのは `PreviewPanel.close`
    nonisolated override func endPreviewPanelControl(_ panel: QLPreviewPanel!) {}
}
