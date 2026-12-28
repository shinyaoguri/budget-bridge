import CoreGraphics
import Foundation
let a = CommandLine.arguments
let p = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
if a[1] == "scroll" {
    CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: p, mouseButton: .left)!.post(tap: .cghidEventTap)
    for _ in 0..<12 { CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -50, wheel2: 0, wheel3: 0)!.post(tap: .cghidEventTap); usleep(30000) }
} else {
    let r = a[1] == "right"
    for t in [CGEventType.mouseMoved, r ? .rightMouseDown : .leftMouseDown, r ? .rightMouseUp : .leftMouseUp] {
        CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: r ? .right : .left)!.post(tap: .cghidEventTap); usleep(80000)
    }
}
