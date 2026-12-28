import os, subprocess, plistlib, time
root = "/tmp/研究費"
cases = {
 "2026年度/科研費A_120万円": {"10_(検討中)": ["2026-12-20_書籍_18000円"], "20_発注済": ["2026-11-02_電子部品_86000円", "2026-12-01_ノートPC_248000円"], "80_完了": ["2026-06-10_旅費_152000円"]},
 "2026年度/科研費B_50万円": {"10_(検討中)": ["2026-12-22_モニター_64000円"], "20_発注済": ["2026-10-15_印刷_33000円"], "80_完了": ["2026-07-01_謝金_120000円"]},
 "2026年度/学内研究費_30万円": {"10_(検討中)": [], "20_発注済": ["2026-12-10_工具_27500円"], "80_完了": ["2026-05-20_消耗品_190000円"]},
 "2026年度/寄附金_20万円": {"10_(検討中)": [], "20_発注済": [], "80_完了": ["2026-08-08_展示_231000円"]},
 "2026年度/共同研究費_80万円": {"10_(検討中)": ["2026-12-11_センサー_90000円"], "20_発注済": ["2026-09-30_試作_140000円"], "80_完了": []},
}
for b, stages in cases.items():
    for s, items in stages.items():
        os.makedirs(f"{root}/{b}/{s}", exist_ok=True)
        for i in items: os.makedirs(f"{root}/{b}/{s}/{i}", exist_ok=True)
real = os.path.realpath(root)
colors = {"科研費A_120万円": "#2C8EFE", "科研費B_50万円": "#E66006", "学内研究費_30万円": "#04A97A", "寄附金_20万円": "#9A71F5", "共同研究費_80万円": "#BF8105"}
rows = [{"path": ["2026年度", k], "color": v} for k, v in colors.items()]
plist = {"budgetColors": {root: rows, real: rows}, "SUEnableAutomaticChecks": False}
open("/tmp/d.plist", "wb").write(plistlib.dumps(plist))
subprocess.run(["defaults", "import", "com.shinyaoguri.BudgetBridge", "/tmp/d.plist"], check=True)
os.makedirs("shots", exist_ok=True)
def sh(*a):
    r = subprocess.run(a, capture_output=True, text=True, timeout=60); print(a[:2], r.returncode, r.stdout[-300:], r.stderr[-1500:]); return r
def osa(s): return sh("osascript", "-e", s)
def shot(n):
    time.sleep(2)
    sh("screencapture", "-x", "-R20,40,1180,674", f"shots/{n}.png")
    sh("sips", "-s", "format", "jpeg", "-s", "formatOptions", "80", f"shots/{n}.png", "--out", f"/tmp/{n}.jpg")
    import base64
    print(f"@@{n}@@" + base64.b64encode(open(f"/tmp/{n}.jpg", "rb").read()).decode() + "@@END")
sh("open", "build/BudgetBridge.app", "--args", "-rootPath", root)
time.sleep(12)
P = 'tell application "System Events" to tell process "BudgetBridge" to '
osa(P + "set frontmost to true")
osa(P + "set position of window 1 to {20, 40}")
osa(P + "set size of window 1 to {1180, 700}")
osa(P + "get {position, size} of window 1")
FIND = """tell application "System Events" to tell process "BudgetBridge"
repeat with e in (entire contents of %s)
try
if %s then
%s
return "found"
end if
end try
end repeat
end tell
return "none" """
sh("swiftc", "click.swift", "-o", "/tmp/click")
def m(kind, x, y): sh("/tmp/click", kind, str(x + 20), str(y + 40)); time.sleep(1)
shot("1-summary")
m("scroll", 640, 400)
shot("2-bars")
m("left", 130, 400)
shot("3-board")
m("right", 130, 270)
shot("4-menu")
osa('tell application "System Events" to key code 53')
osa(P + 'click menu item "予算の色を変える…" of menu 1 of menu bar item 3 of menu bar 1')
shot("5-sheet")
osa(P + "get {position, size, description} of every UI element of sheet 1 of window 1")
osa(FIND % ("sheet 1 of window 1", 'description of e is "赤紫"', "click e"))
shot("6-picked")
osa(FIND % ("sheet 1 of window 1", 'role of e is "AXTextField"', 'set focused of e to true'))
osa('tell application "System Events" to keystroke "a" using command down')
osa('tell application "System Events" to keystroke "300"')
shot("7-invalid")
osa('tell application "System Events" to keystroke "a" using command down')
osa('tell application "System Events" to keystroke "20"')
osa('tell application "System Events" to key code 36')
shot("8-after")
osa('tell application "System Events" to keystroke "z" using command down')
shot("9-undo")
