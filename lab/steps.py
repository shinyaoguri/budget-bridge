import re as _re
# 画面の文字の場所を調べて押す (右端のもの)
(tools / "find.swift").write_text('''
import AppKit
import Vision
let f = "/tmp/find.png"
let p = Process(); p.executableURL = URL(filePath: "/usr/sbin/screencapture"); p.arguments = ["-x", f]; try p.run(); p.waitUntilExit()
let r = VNRecognizeTextRequest(); r.recognitionLanguages = ["ja-JP", "en-US"]
try VNImageRequestHandler(url: URL(filePath: f)).perform([r])
for x in r.results ?? [] { if let t = x.topCandidates(1).first { print(Int(x.boundingBox.midX * 1024), Int((1 - x.boundingBox.midY) * 768), t.string) } }
''')
g["run"]("swiftc", "-o", tools / "find", tools / "find.swift")
def right(text):
    hits = [l.split(" ", 2) for l in g["run"](tools / "find").splitlines() if text in l]
    print("FIND", text, hits, flush=True)
    return max((int(h[0]), int(h[1])) for h in hits)
def at(p, **k): hand("at", *p, **k)

def text():
    lines = [l.split(" ", 2)[2] for l in g["run"](tools / "find").splitlines()]
    return " | ".join(lines)
def opened(n): print("FOLDERS", n, "calendar open:", "日付を消す" in text(), flush=True)
g["new_case"](s)
d = right("2026-12-22"); at(d); shot("1-new")
hand("key", "53"); hand("key", "53"); time.sleep(1)
s.close(); s = g["Screen"](pathlib.Path("build/BudgetBridge.app").resolve(), tools / "pointer", pathlib.Path(tempfile.mkdtemp())); s.arrange()
g["detail"](s); at(right("06-01")); shot("2-detail")
hand("key", "53")
g["run"]("osascript", "-e", 'tell application "System Events" to tell appearance preferences to set dark mode to true'); time.sleep(2)
at(right("06-01")); shot("3-dark")
