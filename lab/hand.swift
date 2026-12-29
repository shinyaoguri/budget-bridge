import AppKit
let a = CommandLine.arguments
func post(_ t: CGEventType, _ p: CGPoint) { CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(120_000) }
if a[1] == "at" { let p = CGPoint(x: Double(a[2])!, y: Double(a[3])!); for t: CGEventType in [.mouseMoved, .leftMouseDown, .leftMouseUp] { post(t, p) } }
if a[1] == "type" { for c in a[2].utf16 { for d in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: d)!; e.keyboardSetUnicodeString(stringLength: 1, unicodeString: [c]); e.post(tap: .cghidEventTap); usleep(40_000) } } }
if a[1] == "key" { for d in [true, false] { let e = CGEvent(keyboardEventSource: nil, virtualKey: CGKeyCode(a[2])!, keyDown: d)!; if a.count > 3 { e.flags = .maskCommand }; e.post(tap: .cghidEventTap); usleep(60_000) } }
