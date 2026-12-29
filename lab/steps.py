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
g["detail"](s)
at(right("248000円")); opened("click amount (want False)"); shot("1-amount")
d = right("06-01")
at(d); opened("click date (want True)")
at(right("見本のノートPC")); opened("click title (want False)")
at(d); hand("key", "48"); opened("tab (want False)")
at((1002, 155)); opened("icon (want True)"); hand("type", "9"); shot("2-icon")
hand("key", "53"); s.close()
work = pathlib.Path(tempfile.mkdtemp()); s = g["Screen"](pathlib.Path("build/BudgetBridge.app").resolve(), tools / "pointer", work); s.arrange()
g["new_case"](s); opened("new case (want False)")
d = right("例: 2026-12-22"); at(d); opened("new: click date (want True)"); shot("3-new")
hand("key", "53"); opened("new: escape (want False)"); shot("4-new-esc")
at(d)
t = g["today"]; m = right(f"{t.year}年{t.month}月"); left = m[0] - 52
import datetime
first = t.replace(day=1); lead = (first.weekday() + 1) % 7; cell = lead + t.day - 1
def cellpos(c): return (left + 12 + (c % 7) * 18, m[1] + 37 + (c // 7) * 18)
at((m[0], m[1])); opened("month title (want True)")
if lead: at(cellpos(0)); opened("grey day (want True)"); shot("5-grey"); at((m[0] + 82, m[1])); opened("center dot"); shot("6-dot")
at(cellpos(cell)); opened("today (want False)"); shot("7-today")
