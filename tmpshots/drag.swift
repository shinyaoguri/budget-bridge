import AppKit
let a = CommandLine.arguments.dropFirst().compactMap(Double.init)
let from = CGPoint(x: a[0], y: a[1]), to = CGPoint(x: a[2], y: a[3])
func post(_ t: CGEventType, _ p: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
}
post(.mouseMoved, from); usleep(300_000)
post(.leftMouseDown, from); usleep(600_000)
for i in 1...40 { let f = Double(i) / 40
    post(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * f, y: from.y + (to.y - from.y) * f)); usleep(30_000) }
usleep(800_000)
post(.leftMouseUp, to)
