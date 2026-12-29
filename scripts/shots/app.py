#!/usr/bin/env python3
"""アプリの決まった画面を撮る (docs/decisions/0234)。

    scripts/shots/app.py <BudgetBridge.app> <出力先>

出力先に `app-*.png` と manifest.json を置く。撮る画面は SCREENS だけで決める。
CI の Mac で動かす前提で、マウスを動かし、アプリの設定を消す。ふだん使う Mac では動かさない。
"""

import datetime
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile
import time

HERE = pathlib.Path(__file__).resolve().parent
BUNDLE_ID = "com.shinyaoguri.BudgetBridge"
# CI の Mac の画面は 1024x768。上の 32 はメニューバー
WINDOW = (0, 32, 1024, 730)

today = datetime.date.today()
YEAR = today.year if today.month >= 4 else today.year - 1

# 見本のフォルダ。公開されるので、実在の予算・取引先・金額を書かない
SAMPLE = {
    "メモ.txt": "消耗品の色: #06A0BA\n旅費の色: #9A71F5\n",
    f"{YEAR}年度/科研費A_120万円": {
        "メモ.txt": "色: #2C8EFE\n発注の締切: %d-02-26\n" % (YEAR + 1),
        f"10_(検討中)/{YEAR}-06-20_見本の書籍_18000円": {},
        f"20_発注済/{YEAR}-05-02_見本の部品_86000円_#消耗品": {},
        f"20_発注済/{YEAR}-06-01_見本のノートPC_248000円_#設備": {
            "メモ.txt": "請求書番号: MIHON-001\n\n型番の控え",
            "見積書.txt": "見本",
        },
        f"80_完了/{YEAR}-04-10_見本の旅費_152000円_#旅費": {},
        "90_(見送り)": {},
    },
    f"{YEAR}年度/共同研究B_80万円": {
        "10_(検討中)": {},
        f"20_発注済/{YEAR}-05-15_見本の計測器_310000円": {},
        "80_完了": {},
    },
}


def run(*command):
    done = subprocess.run([str(c) for c in command], capture_output=True, text=True, timeout=120)
    if done.returncode != 0:
        raise RuntimeError(f"{command[0]}: {done.stdout.strip()} {done.stderr.strip()}")
    return done.stdout.strip()


def make(root, tree):
    root.mkdir(parents=True, exist_ok=True)
    for name, content in tree.items():
        path = root / name
        if isinstance(content, str):
            path.write_text(content, encoding="utf-8")
        else:
            make(path, content)


class Screen:
    """見本のフォルダを開いたアプリ。画面ごとに起動し直し、前の画面の操作を残さない。"""

    def __init__(self, app, pointer, work):
        self.pointer = pointer
        root = work / "研究費"
        make(root, SAMPLE)
        subprocess.run(["defaults", "delete", BUNDLE_ID], capture_output=True)
        self.process = subprocess.Popen(
            [str(app / "Contents/MacOS/BudgetBridge"), "-rootPath", str(root)]
            + ["-SUEnableAutomaticChecks", "NO", "-ApplePersistenceIgnoreState", "YES"]
            + ["-AppleLanguages", "(ja)", "-AppleLocale", "ja_JP"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

    def tell(self, script):
        return run(
            "osascript",
            "-e",
            'tell application "System Events" to tell '
            f"(first process whose unix id is {self.process.pid}) to {script}",
        )

    def arrange(self):
        for _ in range(30):
            time.sleep(1)
            try:
                if int(self.tell("count windows")) > 0:
                    break
            except RuntimeError:
                pass
        else:
            raise RuntimeError("ウィンドウが出ない")
        x, y, width, height = WINDOW
        self.tell("set frontmost to true")
        self.tell(f"set position of window 1 to {{{x}, {y}}}")
        self.tell(f"set size of window 1 to {{{width}, {height}}}")
        time.sleep(3)

    def click(self, text):
        """画面の文字を探して押す。"""
        run(self.pointer, "click", text)
        time.sleep(2)

    def menu(self, menu, item):
        self.tell(f'click menu item "{item}" of menu 1 of menu bar item "{menu}" of menu bar 1')
        time.sleep(2)

    def save(self, file):
        run(self.pointer, "park")
        time.sleep(2)
        run("screencapture", "-x", "-R" + ",".join(map(str, WINDOW)), file)

    def close(self):
        self.process.kill()
        self.process.wait()


def board(screen):
    screen.click("科研費A")


def detail(screen):
    board(screen)
    screen.click("見本のノート")


def new_case(screen):
    board(screen)
    screen.menu("ファイル", "新しい案件…")


def edit_budget(screen):
    board(screen)
    screen.menu("ファイル", "予算の名前・金額・期間を変える…")


def settings(pane=None):
    """設定を開き、上のボタンで `pane` に移る。"""

    def open_settings(screen):
        screen.tell('keystroke "," using command down')
        time.sleep(2)
        if pane:
            screen.tell(f'click button "{pane}" of toolbar 1 of window 1')
            time.sleep(2)

    return open_settings


def budget_stages(screen):
    """段階の設定で、1 つ目の予算を選ぶ。"""
    settings("段階")(screen)
    screen.click("これから作る予算")
    # 予算の名前は後ろのウィンドウにもあるので、文字では押せない
    screen.tell("key code 125")
    screen.tell("key code 36")
    time.sleep(2)


def tmp_change(screen):
    settings("段階")(screen)
    screen.click("見送り")


def tmp_close(screen):
    tmp_change(screen)
    screen.tell('keystroke "w" using command down')
    time.sleep(2)


def tmp_save(screen):
    tmp_close(screen)
    screen.click("編集を続ける")
    screen.click("保存")
    time.sleep(2)


def tmp_menu(screen):
    board(screen)
    screen.tell("click at {251, 211}")
    time.sleep(1)
    screen.tell("key code 125")
    screen.tell("key code 125")
    screen.tell("key code 36")
    time.sleep(3)


# (ファイル名, 説明, 起動した後の操作)。画面を足すときは、ここに 1 行足す
SCREENS = [
    ("tmp-change", "一時: 変えた", tmp_change),
    ("tmp-close", "一時: 閉じる", tmp_close),
    ("tmp-save", "一時: 保存", tmp_save),
    ("tmp-menu", "一時: 予算の…", tmp_menu),
    ("app-summary", "すべての予算", lambda screen: None),
    ("app-board", "予算のカンバン", board),
    ("app-detail", "案件の詳細", detail),
    ("app-new-case", "新しい案件", new_case),
    ("app-new-budget", "新しい予算", lambda screen: screen.menu("ファイル", "新しい予算…")),
    ("app-edit-budget", "予算の名前・金額・期間", edit_budget),
    ("app-settings", "設定の書類", settings()),
    ("app-settings-stages", "設定の段階 (これから作る予算)", settings("段階")),
    ("app-settings-budget-stages", "設定の段階 (1 つの予算)", budget_stages),
    ("app-settings-kinds", "設定の支出の種別", settings("支出の種別")),
]


def main():
    app, out = pathlib.Path(sys.argv[1]).resolve(), pathlib.Path(sys.argv[2])
    if os.environ.get("CI") != "true":
        sys.exit("アプリの設定を消すので、CI の外では動かさない")
    out.mkdir(parents=True, exist_ok=True)
    tools = pathlib.Path(tempfile.mkdtemp())
    pointer = tools / "pointer"
    run("swiftc", "-o", pointer, HERE / "pointer.swift")
    run("defaults", "write", "com.apple.dock", "autohide", "-bool", "true")
    subprocess.run(["killall", "Dock"])

    manifest, failed = [], []
    for name, caption, steps in SCREENS:
        work = pathlib.Path(tempfile.mkdtemp())
        screen = Screen(app, pointer, work)
        try:
            screen.arrange()
            steps(screen)
            screen.save(out / f"{name}.png")
            manifest.append({"file": f"{name}.png", "caption": caption})
            print(f"撮った: {name}", flush=True)
        except (RuntimeError, subprocess.TimeoutExpired) as error:
            failed.append(name)
            print(f"::warning::{name} を撮れなかった: {error}", flush=True)
        finally:
            screen.close()
            shutil.rmtree(work)
    (out / "manifest.json").write_text(json.dumps(manifest, ensure_ascii=False), encoding="utf-8")
    if failed:
        sys.exit("撮れなかった画面: " + " ".join(failed))


main()
