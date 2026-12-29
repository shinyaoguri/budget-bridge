import AppKit
import SwiftUI
setvbuf(stdout, nil, _IONBF, 0)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let window = NSWindow(contentRect: NSRect(x: 60, y: 380, width: 700, height: 300), styleMask: [.titled], backing: .buffered, defer: false)
let picker = NSDatePicker(frame: NSRect(x: 30, y: 230, width: 130, height: 24))
picker.datePickerStyle = .textField; picker.datePickerElements = .yearMonthDay; picker.presentsCalendarOverlay = true
picker.locale = Locale(identifier: "ja_JP"); picker.dateValue = .now
struct S: View { @State var d = Date.now
    var body: some View { Form { DatePicker("日付", selection: $d, displayedComponents: .date).datePickerStyle(.compact) }.formStyle(.grouped).environment(\.locale, Locale(identifier: "ja_JP")) } }
let host = NSHostingView(rootView: S()); host.frame = NSRect(x: 330, y: 160, width: 350, height: 120)
window.contentView!.addSubview(picker); window.contentView!.addSubview(host)
window.makeKeyAndOrderFront(nil); app.activate(ignoringOtherApps: true)
func pause(_ s: Double) async { try? await Task.sleep(for: .seconds(s)) }
func dump(_ v: NSView, _ d: Int, _ root: NSView) { print("TREE", String(repeating: "  ", count: d) + v.className, v.convert(v.bounds, to: root)); if d < 9 { v.subviews.forEach { dump($0, d + 1, root) } } }
func windows() { for w in NSApp.windows where w !== window && w.isVisible { print("WINDOW", w.className, w.frame); if let c = w.contentView { dump(c.superview ?? c, 0, c.superview ?? c) } } }
func click(_ v: NSView, _ dx: Double) async {
    let r = window.convertToScreen(v.convert(v.bounds, to: nil)); let p = CGPoint(x: r.minX + dx, y: NSScreen.screens[0].frame.height - r.midY)
    for t: CGEventType in [.mouseMoved, .leftMouseDown, .leftMouseUp] { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); await pause(0.12) }
    await pause(1.2)
}
func shot(_ n: String) { let f = "/tmp/\(n).png"; let p = Process(); p.executableURL = URL(filePath: "/usr/sbin/screencapture"); p.arguments = ["-x", f]; try? p.run(); p.waitUntilExit()
    print("IMG \(n) \(try! Data(contentsOf: URL(filePath: f)).base64EncodedString())") }
func all(_ v: NSView) -> [NSView] { [v] + v.subviews.flatMap(all) }
Task { @MainActor in
    await pause(2)
    await click(picker, 30); print("== AppKit overlay"); windows(); shot("1-appkit")
    window.makeFirstResponder(nil); await pause(1)
    if let s = all(host).first(where: { $0 is NSDatePicker }) { await click(s, 30); print("== SwiftUI compact"); windows(); shot("2-swiftui") } else { print("no swiftui picker") }
    exit(0)
}
app.run()
