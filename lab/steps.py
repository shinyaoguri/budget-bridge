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
g["detail"](s)
shot("1-detail")
amount = right("248000円")
at(amount); hand("type", "+500"); shot("2-amount")
d = right("06-01")
at(d); shot("3-open")
hand("type", "x"); shot("4-typed")
hand("key", "51"); shot("5-deleted")
hand("key", "53"); shot("6-escape")
at(d); shot("7-again")
# 欄の下に出る、見出しの右の矢印を探す
m = right("2026年6月")
arrow = (m[0] + 100, m[1])
at((m[0] + 95, m[1])); shot("8-next")
at((m[0] + 40, m[1] + 91)); hand("key", "53", wait=0.5); shot("9-picked")
time.sleep(3); shot("a-after")
at(d); shot("b-reopen")
at(right("日付を消す")); time.sleep(3); shot("c-cleared")
hand("key", "6", "cmd"); time.sleep(3); shot("d-undone")
