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
    time.sleep(3); sh("screencapture", "-x", "-R0,0,1024,768", f"shots/{n}.png")
    sh("sips", "-s", "format", "jpeg", "-s", "formatOptions", "75", f"shots/{n}.png", "--out", f"/tmp/{n}.jpg")
    print(f"@@{n}@@" + base64.b64encode(open(f"/tmp/{n}.jpg", "rb").read()).decode() + "@@END", flush=True)
sh("sh", "-c", "swiftc -o /tmp/ui ui.swift; defaults write com.apple.dock autohide -bool true; killall Dock")
sh("open", "build/BudgetBridge.app", "--args", "-rootPath", root)
time.sleep(12)
P = 'tell application "System Events" to tell process "BudgetBridge" to '
osa(P + "set frontmost to true"); osa(P + "set position of window 1 to {0, 32}"); osa(P + "set size of window 1 to {1024, 730}")
def ui(*a): sh("/tmp/ui", *map(str, a)); time.sleep(2)
def esc(): osa('tell application "System Events" to key code 53'); time.sleep(2)
ui("click", "科研費A")
ui("click", "見本のノート")
shot("1-detail")
ui("right", "見本のノート")
shot("2-menu")
esc()
ui("click", "Finder で開く", 75)
time.sleep(3)
shot("3-panel")
osa(P + "get entire contents of sheet 1 of window 1")
esc()
ui("click", "見本の部品")
ui("click", "Finder で開く", 75)
shot("4-omitted")
ui("click", "残りを印刷")
time.sleep(3)
shot("5-rest")
esc()
shot("6-end")
