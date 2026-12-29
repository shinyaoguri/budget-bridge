import os, subprocess, plistlib, time, base64, sys
root = "/tmp/研究費"
os.makedirs(f"{root}/2026年度/科研費A_120万円/20_発注済/2026-11-02_見本の部品_86000円", exist_ok=True)
os.makedirs("shots", exist_ok=True)
def sh(*a):
    r = subprocess.run(a, capture_output=True, text=True, timeout=90); print(a[:3], r.returncode, r.stdout[-1500:], r.stderr[-1500:], flush=True); return r
open("/tmp/d.plist", "wb").write(plistlib.dumps({"SUEnableAutomaticChecks": False, "AppleLanguages": ["ja"], "AppleLocale": "ja_JP"}))
sh("defaults", "import", "com.shinyaoguri.BudgetBridge", "/tmp/d.plist")
sh("sh", "-c", "swiftc -o /tmp/ui ui.swift; defaults write com.apple.dock autohide -bool true; killall Dock")
P = 'tell application "System Events" to tell process "BudgetBridge" to '
def osa(s): return sh("osascript", "-e", s)
def shot(n):
    time.sleep(3); sh("screencapture", "-x", "-R0,0,1024,768", f"shots/{n}.png")
    sh("sips", "-s", "format", "jpeg", "-s", "formatOptions", "85", f"shots/{n}.png", "--out", f"/tmp/{n}.jpg")
    print(f"@@{n}@@" + base64.b64encode(open(f"/tmp/{n}.jpg", "rb").read()).decode() + "@@END", flush=True)
def ui(*a): sh("/tmp/ui", *map(str, a)); time.sleep(3)
def start():
    sh("open", "build/BudgetBridge.app", "--args", "-rootPath", root); time.sleep(12)
    osa(P + "set frontmost to true"); osa(P + "set position of window 1 to {0, 32}"); osa(P + "set size of window 1 to {1024, 730}")
def running(label): time.sleep(4); print("@@CHECK", label, "動いている" if sh("pgrep", "-x", "BudgetBridge").returncode == 0 else "終了した", flush=True)
ABOUT = P + 'click menu item "BudgetBridge について" of menu 1 of menu bar item 2 of menu bar 1'
def close(w): osa(P + f'click button 1 of (first window whose name {w})')
start()
close('starts with "すべての予算"')
running("メインだけを閉じた後 (終了するはず)")
start()
osa(ABOUT); time.sleep(3)
close('is "BudgetBridge について"')
running("「について」だけを閉じた後 (動くはず)")
osa(ABOUT); time.sleep(3)
osa(P + 'set value of attribute "AXMinimized" of (first window whose name starts with "すべての予算") to true'); time.sleep(2)
close('is "BudgetBridge について"')
running("メインをしまい「について」を閉じた後 (動くはず)")
osa(P + "get name of every window")
osa(P + 'set value of attribute "AXMinimized" of (first window whose name starts with "すべての予算") to false'); time.sleep(2)
osa(ABOUT); time.sleep(3)
close('starts with "すべての予算"')
running("メインを閉じ「について」が残った後 (動くはず)")
close('is "BudgetBridge について"')
running("すべて閉じた後 (終了するはず)")
start()
osa(ABOUT); time.sleep(3)
ui("click", "バージョン"); time.sleep(5)
osa('tell application "Safari" to get URL of front document')
