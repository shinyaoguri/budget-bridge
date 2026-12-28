import os, subprocess, plistlib, time, base64
root = "/tmp/研究費"
B = f"{root}/2026年度/科研費A_120万円"
for s, items in {"10_(検討中)": ["2026-12-20_見本の書籍_18000円"], "20_発注済": ["2026-11-02_見本の部品_86000円", "2026-12-01_見本のノートPC_248000円"], "80_完了": ["2026-06-10_見本の旅費_152000円"]}.items():
    for i in items: os.makedirs(f"{B}/{s}/{i}", exist_ok=True)
os.makedirs("shots", exist_ok=True)
def sh(*a):
    r = subprocess.run(a, capture_output=True, text=True, timeout=90); print(a[:3], r.returncode, r.stdout[-1500:], r.stderr[-1500:], flush=True); return r
sh("swift", "makepdf.swift")
sh("sh", "-c", "sudo lpadmin -p Mihon -D 見本のプリンタ -E -v file:///dev/null -P /System/Library/Frameworks/ApplicationServices.framework/Versions/A/Frameworks/PrintCore.framework/Versions/A/Resources/Generic.ppd; sudo lpadmin -d Mihon; lpstat -t")
open("/tmp/d.plist", "wb").write(plistlib.dumps({"SUEnableAutomaticChecks": False, "AppleLanguages": ["ja"], "AppleLocale": "ja_JP"}))
sh("defaults", "import", "com.shinyaoguri.BudgetBridge", "/tmp/d.plist")
def osa(s): return sh("osascript", "-e", s)
def shot(n):
    time.sleep(3); sh("screencapture", "-x", "-R20,40,1180,700", f"shots/{n}.png")
    sh("sips", "-s", "format", "jpeg", "-s", "formatOptions", "75", f"shots/{n}.png", "--out", f"/tmp/{n}.jpg")
    print(f"@@{n}@@" + base64.b64encode(open(f"/tmp/{n}.jpg", "rb").read()).decode() + "@@END", flush=True)
sh("open", "build/BudgetBridge.app", "--args", "-rootPath", root)
time.sleep(12)
P = 'tell application "System Events" to tell process "BudgetBridge" to '
osa(P + "set frontmost to true"); osa(P + "set position of window 1 to {20, 40}"); osa(P + "set size of window 1 to {1180, 700}")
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
def find(w, c, a): return osa(FIND % (w, c, a))
find("window 1", 'role of e is "AXOutline"', "set selected of row 3 of e to true")
time.sleep(2)
def card(t): find("window 1", f'role of e is "AXButton" and ((name of e as text) contains "{t}" or (description of e as text) contains "{t}")', "click e")
card("ノートPC")
shot("1-detail")
find("window 1", 'role of e is "AXButton" and ((name of e as text) contains "まとめて印刷" or (description of e as text) contains "まとめて印刷")', "click e")
time.sleep(4)
shot("2-panel")
osa(P + "get entire contents of sheet 1 of window 1")
osa('tell application "System Events" to key code 53')
time.sleep(2)
card("ノートPC")
find("window 1", 'role of e is "AXButton" and ((name of e as text) contains "ノートPC" or (description of e as text) contains "ノートPC")', 'perform action "AXShowMenu" of e')
shot("3-menu")
osa('tell application "System Events" to key code 53')
card("見本の部品")
time.sleep(2)
find("window 1", 'role of e is "AXButton" and ((name of e as text) contains "まとめて印刷" or (description of e as text) contains "まとめて印刷")', "click e")
shot("4-omitted")
osa('tell application "System Events" to key code 36')
shot("5-rest")
