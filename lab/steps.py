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
d = right("2026-12-22"); at(d)
t = g["today"]; m = right(f"{t.year}年{t.month}月")
lead = (t.replace(day=1).weekday() + 1) % 7; cell = lead + t.day - 1
def cellpos(c): return (m[0] - 24 + (c % 7) * 18.3, m[1] + 36 + (c // 7) * 18)
at(cellpos(0)); opened("grey day (want True)"); shot("1-grey"); hand("key", "53")
at(d); at(cellpos(cell)); opened("today (want False)"); shot("2-today")
