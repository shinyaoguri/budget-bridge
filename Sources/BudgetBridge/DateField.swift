import AppKit
import BudgetBridgeCore
import SwiftUI

/// 日付を打つ欄。クリックすると macOS 標準のカレンダーが開き、開いたまま打つこともできる。
///
/// 標準の `DatePicker` は空の値を持てず、日付の無い取引に今日の日付が入ってしまうので、欄は文字のままにする。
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
            if isShown { panel.open(from: area, at: day) } else { panel.popover.close() }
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
        let point = convert(event.locationInWindow, from: nil)
        // 見えている範囲 (`visibleRect`) は、中身を切り抜かない部品では、隣の欄まで広がる
        guard clicked != nil, event.window === window, window?.attachedSheet == nil,
            bounds.contains(point), visibleRect.contains(point)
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
    private let content = NSView()
    private let buttons: NSStackView
    private var picker: DayPicker?
    private let clearButton = NSButton()

    override init() {
        let today = NSButton(title: "今日", target: nil, action: #selector(chooseToday))
        clearButton.title = "日付を消す"
        clearButton.action = #selector(clear)
        buttons = NSStackView(views: [today, clearButton])
        super.init()
        // 両端を、上のカレンダーの罫線の端に揃える
        buttons.distribution = .equalSpacing
        buttons.translatesAutoresizingMaskIntoConstraints = false
        for button in [today, clearButton] {
            button.target = self
            button.controlSize = .small
            button.refusesFirstResponder = true
        }
        content.addSubview(buttons)
        NSLayoutConstraint.activate([
            buttons.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Margin.side),
            buttons.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -Margin.side),
            buttons.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -Margin.vertical),
        ])
        let controller = NSViewController()
        controller.view = content
        popover.contentViewController = controller
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
    }

    /// 標準の「カレンダー」アプリ (macOS 26) の吹き出しで測った、縁から中身までの間
    private enum Margin {
        static let side: CGFloat = 16
        static let vertical: CGFloat = 20
    }

    /// 欄の内容に合わせる。読めない間は、前に出した月のままにする
    func show(_ day: CalendarDate?, canClear: Bool) {
        clearButton.isEnabled = canClear
        guard let picker, let date = day?.noon, picker.dateValue != date else { return }
        picker.dateValue = date
    }

    /// - Parameter day: 初めに出す日。無ければ今日
    func open(from area: NSView, at day: CalendarDate?) {
        guard !popover.isShown, area.window != nil else { return }
        // 前に送った月は、値を入れ直しても戻らないので、開くたびに作る
        picker?.removeFromSuperview()
        let picker = DayPicker(day: day ?? .today)
        picker.picked = { [weak self] in self?.choose($0) }
        picker.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.topAnchor.constraint(
                equalTo: content.topAnchor, constant: Margin.vertical - DayPicker.blank.height),
            picker.leadingAnchor.constraint(
                equalTo: content.leadingAnchor, constant: Margin.side - DayPicker.blank.width),
            picker.trailingAnchor.constraint(
                equalTo: content.trailingAnchor, constant: DayPicker.blank.width - Margin.side),
            picker.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -8),
        ])
        self.picker = picker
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
    /// 部品の端から、見えている罫線と月の名前までの間
    static let blank = CGSize(width: 3, height: 6)
    var picked: (CalendarDate) -> Void = { _ in }
    private var isPicking = false

    init(day: CalendarDate) {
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
        if let noon = day.noon { dateValue = noon }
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
