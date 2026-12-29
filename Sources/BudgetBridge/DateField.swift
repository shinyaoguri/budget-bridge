import AppKit
import BudgetBridgeCore
import SwiftUI

/// 日付を打つ欄。クリックすると macOS 標準のカレンダーが開き、開いたまま打つこともできる。
///
/// 標準の `DatePicker` は空の値を持てず、日付の無い案件に今日の日付が入ってしまうので、欄は文字のままにする。
struct DateField: View {
    @Binding var text: String
    /// 欄にある日付。空か、読めなければ `nil`
    let day: CalendarDate?
    /// カレンダーで選んだとき。消すなら `nil`
    let choose: (CalendarDate?) -> Void
    let submit: () -> Void
    @FocusState private var isFocused: Bool
    @State private var isOpen = false

    var body: some View {
        LabeledContent("日付") {
            HStack(spacing: 6) {
                TextField("日付", text: $text, prompt: Text("例: 2026-12-22"))
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .focused($isFocused)
                    .onSubmit {
                        isOpen = false
                        submit()
                    }
                    .background {
                        CalendarPopover(isOpen: $isOpen, day: day, canClear: !text.isEmpty) {
                            isOpen = false
                            choose($0)
                        }
                    }
                Button("カレンダーを開く", systemImage: "calendar") {
                    isFocused = true
                    isOpen = true
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .help("カレンダーから日付を選ぶ")
            }
        }
        .onChange(of: isFocused) { if !isFocused { isOpen = false } }
    }
}

/// 後ろに敷いた欄がクリックされるとカレンダーを開く。開いている間も、打った文字は欄に入る。
///
/// SwiftUI の `popover` は、開くと欄からキーボードの入力を奪うので使わない。
private struct CalendarPopover: NSViewRepresentable {
    @Environment(\.isEnabled) private var isEnabled
    @Binding var isOpen: Bool
    let day: CalendarDate?
    let canClear: Bool
    let choose: (CalendarDate?) -> Void

    func makeCoordinator() -> CalendarPanel { CalendarPanel() }

    func makeNSView(context: Context) -> ClickArea { ClickArea() }

    func updateNSView(_ area: ClickArea, context: Context) {
        let panel = context.coordinator
        area.clicked = isEnabled ? { isOpen = true } : nil
        panel.choose = choose
        panel.closed = { isOpen = false }
        let isShown = isOpen && isEnabled
        // 描いている途中に開け閉めすると、閉じた知らせで状態を変えることになる
        Task { @MainActor in
            panel.show(day, canClear: canClear)
            if isShown { panel.open(from: area) } else { panel.popover.close() }
        }
    }

    static func dismantleNSView(_ area: ClickArea, coordinator panel: CalendarPanel) {
        area.stopWatching()
        panel.closed = {}
        panel.popover.close()
    }
}

/// 前にある欄がクリックを受けるので、アプリに届いたクリックの場所を見る
private final class ClickArea: NSView {
    var clicked: (() -> Void)?
    private var monitor: Any?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopWatching()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.notice(event)
            return event
        }
    }

    func stopWatching() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func notice(_ event: NSEvent) {
        guard clicked != nil, event.window === window, window?.attachedSheet == nil,
            visibleRect.contains(convert(event.locationInWindow, from: nil))
        else { return }
        // 開いたままクリックすると一度閉じるので、欄がクリックを受け終えてから開く
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated { self?.clicked?() }
        }
    }
}

/// 標準のカレンダーと、その下のボタン
@MainActor private final class CalendarPanel: NSObject, NSPopoverDelegate {
    var choose: (CalendarDate?) -> Void = { _ in }
    var closed: () -> Void = {}
    let popover = NSPopover()
    private let picker = DayPicker()
    private let clearButton = NSButton()

    override init() {
        super.init()
        picker.picked = { [weak self] in self?.choose($0) }
        let today = NSButton(title: "今日", target: self, action: #selector(chooseToday))
        clearButton.title = "日付を消す"
        clearButton.target = self
        clearButton.action = #selector(clear)
        let buttons = NSStackView(views: [today, clearButton])
        for button in [today, clearButton] {
            button.controlSize = .small
            button.refusesFirstResponder = true
        }
        let stack = NSStackView(views: [picker, buttons])
        stack.orientation = .vertical
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        let controller = NSViewController()
        controller.view = stack
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
    }

    /// 空の欄では、今日の月を出す
    func show(_ day: CalendarDate?, canClear: Bool) {
        clearButton.isEnabled = canClear
        // 入れ直すと、送った月が戻ってしまう
        guard !popover.isShown || day != nil, let date = (day ?? .today).noon, picker.dateValue != date
        else { return }
        picker.dateValue = date
    }

    func open(from area: NSView) {
        guard !popover.isShown, area.window != nil else { return }
        // 日付は欄の右端に出る
        let width = min(area.bounds.width, 90)
        popover.show(
            relativeTo: NSRect(
                x: area.bounds.maxX - width, y: area.bounds.minY, width: width, height: area.bounds.height),
            of: area, preferredEdge: area.isFlipped ? .maxY : .minY)
    }

    func popoverDidClose(_ notification: Notification) { closed() }

    @objc private func chooseToday() { choose(.today) }
    @objc private func clear() { choose(nil) }
}

/// 日をクリックしたときだけ知らせるカレンダー。
///
/// 標準のアクションは、月の名前や、前後の月の薄い日を押したときにも、値の変わらないまま届く。
/// 日を押したときにだけ値の確認 (`validateProposedDateValue`) が来るので、それで見分ける。
/// 選んである日をもう一度押したときも来るので、空の欄で今日を選べる。
private final class DayPicker: NSDatePicker, NSDatePickerCellDelegate {
    var picked: (CalendarDate) -> Void = { _ in }
    private var isPicking = false

    init() {
        super.init(frame: .zero)
        datePickerStyle = .clockAndCalendar
        datePickerElements = .yearMonthDay
        locale = Locale(identifier: "ja_JP")
        calendar = Calendar(identifier: .gregorian)
        minDate = CalendarDate(year: 2000, month: 1, day: 1)?.noon
        maxDate = CalendarDate(year: 2099, month: 12, day: 31)?.noon
        isBezeled = false
        drawsBackground = false
        focusRingType = .none
        delegate = self
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    /// 打つ文字を、欄で受け続ける
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// マウスを離すまで戻らない
    override func mouseDown(with event: NSEvent) {
        isPicking = false
        super.mouseDown(with: event)
        guard isPicking, let day = CalendarDate(dateValue) else { return }
        isPicking = false
        picked(day)
    }

    func datePickerCell(
        _ datePickerCell: NSDatePickerCell,
        validateProposedDateValue proposedDateValue: AutoreleasingUnsafeMutablePointer<NSDate>,
        timeInterval proposedTimeInterval: UnsafeMutablePointer<TimeInterval>?
    ) {
        isPicking = true
    }
}

extension CalendarDate {
    /// この Mac の時刻での日付。2000〜2099 年の外なら `nil`
    init?(_ date: Date) {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: date)
        guard let year = parts.year, let month = parts.month, let day = parts.day else { return nil }
        self.init(year: year, month: month, day: day)
    }

    /// この日の正午。0 時は、夏時間の変わり目に無いことがある
    var noon: Date? {
        Calendar(identifier: .gregorian).date(
            from: DateComponents(year: year, month: month, day: day, hour: 12))
    }
}
