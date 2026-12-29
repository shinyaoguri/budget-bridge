import AppKit
import SwiftUI

setvbuf(stdout, nil, _IONBF, 0)
final class Model: ObservableObject {
    @Published var textA = ""
    @Published var textB = ""
    @Published var openA = false
    @Published var date = Date.now
}
let model = Model()

final class DayPicker: NSDatePicker {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        let before = dateValue
        print("   mouseDown at", convert(event.locationInWindow, from: nil), "bounds", bounds)
        super.mouseDown(with: event)
        print("   mouseDown returned; changed:", before != dateValue)
    }
    override func mouseUp(with event: NSEvent) { print("   mouseUp reached view"); super.mouseUp(with: event) }
}
final class Target: NSObject {
    @objc func fire(_ p: NSDatePicker) {
        print("   ACTION", p.dateValue, "event", NSApp.currentEvent.map { "\($0.type.rawValue)" } ?? "nil")
    }
    @objc func press(_ b: NSButton) { print("   BUTTON", b.title) }
}
let target = Target()

struct FormView: View {
    @ObservedObject var m = model
    @FocusState var fa: Bool
    @FocusState var fb: Bool
    var body: some View {
        Form {
            TextField("その他", text: .constant("x"))
            TextField("A", text: $m.textA).focused($fa)
                .popover(isPresented: $m.openA, arrowEdge: .bottom) {
                    DatePicker("", selection: Binding(get: { m.date }, set: { print("   SwiftUI SET", $0); m.date = $0 }), displayedComponents: .date)
                        .datePickerStyle(.graphical).labelsHidden().padding()
                }
                .onChange(of: fa) { print("   focus A", fa); if fa { m.openA = true } }
            TextField("B", text: $m.textB).focused($fb)
                .onChange(of: fb) { print("   focus B", fb) }
        }.formStyle(.grouped).frame(width: 420, height: 260)
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 100, y: 420, width: 420, height: 260), styleMask: [.titled], backing: .buffered, defer: false)
window.title = "lab"
window.contentView = NSHostingView(rootView: FormView())
window.makeKeyAndOrderFront(nil)
app.activate(ignoringOtherApps: true)

let picker = DayPicker()
picker.datePickerStyle = .clockAndCalendar
picker.datePickerElements = .yearMonthDay
picker.locale = Locale(identifier: "ja_JP")
picker.calendar = Calendar(identifier: .gregorian)
picker.isBezeled = false
picker.drawsBackground = false
picker.dateValue = .now
picker.target = target
picker.action = #selector(Target.fire)
let today = NSButton(title: "今日", target: target, action: #selector(Target.press))
let clear = NSButton(title: "日付を消す", target: target, action: #selector(Target.press))
let row = NSStackView(views: [today, clear])
let stack = NSStackView(views: [picker, row])
stack.orientation = .vertical
stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
let controller = NSViewController()
controller.view = stack
let popover = NSPopover()
popover.contentViewController = controller
popover.behavior = .transient

func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
func flip(_ p: NSPoint) -> CGPoint { CGPoint(x: p.x, y: NSScreen.screens[0].frame.height - p.y) }
func click(_ screen: NSPoint, _ label: String) async {
    print("CLICK", label)
    let p = flip(screen)
    for t: CGEventType in [.mouseMoved, .leftMouseDown, .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
        await pause(0.12)
    }
    await pause(0.7); state()
}
func key(_ code: CGKeyCode, _ label: String) async {
    print("KEY", label)
    for d in [true, false] { CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: d)?.post(tap: .cghidEventTap); await pause(0.05) }
    await pause(0.5); state()
}
func state() {
    print("   state key:", NSApp.keyWindow?.className ?? "nil", "main responder:", window.firstResponder?.className ?? "nil",
        "A:", model.textA, "B:", model.textB, "openA:", model.openA, "popover:", popover.isShown, "picker:", picker.dateValue)
}
func shot(_ name: String) {
    let f = "/tmp/\(name).jpg"
    for a in [["/usr/sbin/screencapture", "-x", "-tjpg", f], ["/usr/bin/sips", "-s", "formatOptions", "60", f]] {
        let p = Process(); p.executableURL = URL(filePath: a[0]); p.arguments = Array(a.dropFirst()); p.standardOutput = FileHandle.nullDevice
        try? p.run(); p.waitUntilExit()
    }
    if let d = try? Data(contentsOf: URL(filePath: f)) { print("IMG \(name) \(d.base64EncodedString())") }
}
func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
func center(_ v: NSView, dx: Double = 0.5, dy: Double = 0.5) -> NSPoint {
    let r = v.window!.convertToScreen(v.convert(v.bounds, to: nil))
    return NSPoint(x: r.minX + r.width * dx, y: r.minY + r.height * dy)
}
func pickerPoints(_ v: NSView) -> [(String, NSPoint)] {
    // 見出しの右端の矢印と、日の並び
    [("header right", center(v, dx: 0.93, dy: 0.94)), ("header left-ish", center(v, dx: 0.70, dy: 0.94)), ("day row 3", center(v, dx: 0.5, dy: 0.45))]
}

Task { @MainActor in
    await pause(2)
    let fields = all(window.contentView!).compactMap { $0 as? NSTextField }.filter(\.isEditable).sorted { center($0).y > center($1).y }
    print("fields", fields.count)
    print("== A: SwiftUI")
    await click(center(fields[1]), "field A")
    await key(25, "9")
    shot("a-open")
    if let w = NSApp.windows.first(where: { $0.className.contains("Popover") && $0.isVisible }), let v = all(w.contentView!).first(where: { $0 is NSDatePicker }) {
        print("picker bounds", v.bounds, "flipped", v.isFlipped)
        for (l, p) in pickerPoints(v) { await click(p, l); if !model.openA { print("closed"); break } }
        shot("a-after")
    } else { print("no SwiftUI picker", NSApp.windows.map(\.className)) }
    model.openA = false
    await pause(1)
    print("== B: AppKit")
    await click(center(fields[2]), "field B")
    popover.show(relativeTo: fields[2].bounds, of: fields[2], preferredEdge: .maxY)
    await pause(1); state()
    await key(25, "9 (as shown)")
    window.makeKey(); print("made main key"); state()
    await key(28, "8 (after makeKey)")
    shot("b-open")
    print("picker bounds", picker.bounds, "subviews", all(picker).map { "\($0.className) \($0.frame)" })
    // 選んである日(今日)そのものを、上から下・左から右に調べる
    for (l, p) in pickerPoints(picker) { await click(p, l) }
    shot("b-after")
    picker.dateValue = .now
    await pause(0.3)
    print("== 選んである日を、もう一度押す")
    for dy in [0.70, 0.58, 0.46, 0.34, 0.22, 0.10] {
        for dx in [0.07, 0.5, 0.93] {
            await click(center(picker, dx: dx, dy: dy), "grid \(dx) \(dy)")
            if dx == 0.5 { await click(center(picker, dx: dx, dy: dy), "SAME AGAIN") }
        }
    }
    window.makeKey(); state()
    await click(center(today), "today button while popover not key")
    window.makeKey()
    await key(53, "escape")
    popover.close()
    exit(0)
}
app.run()
