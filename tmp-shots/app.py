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
    f"{YEAR}年度/科研費A_120万円": {
        "メモ.txt": "色: #2C8EFE\n発注の締切: %d-02-26\n" % (YEAR + 1),
        f"10_(検討中)/{YEAR}-06-20_見本の書籍_18000円": {},
        f"20_発注済/{YEAR}-05-02_見本の部品_86000円_#消耗品 #展示": {},
        f"20_発注済/{YEAR}-06-01_見本のノートPC_248000円_#設備": {
            "メモ.txt": "請求書番号: MIHON-001\n\n型番の控え",
            "見積書.txt": "見本",
        },
        f"80_完了/{YEAR}-04-10_見本の出張_152000円_#旅費": {},
        f"80_完了/{YEAR}-05-11_見本の講演_30000円_#旅費 #謝金": {},
        f"80_完了/{YEAR}-05-12_見本の封筒_4200円": {},
        "90_(見送り)": {},
    },
    f"{YEAR}年度/共同研究B_80万円": {
        "メモ.txt": "支出の種別: 物品費、旅費、人件費・謝金\n",
        "10_(検討中)": {},
        f"20_発注済/{YEAR}-05-15_見本の計測器_310000円_#物品費": {},
        "80_完了": {},
    },
}


def run(*command):
    done = subprocess.run([str(c) for c in command], capture_output=True, text=True, timeout=120)
    if done.returncode != 0:
        raise RuntimeError(f"{command[0]}: {done.stdout.strip()} {done.stderr.strip()}")
    return done.stdout.strip()


def make(root, tree):
    for name, content in tree.items():
        path = root / name
        if isinstance(content, str):
            path.write_text(content, encoding="utf-8")
        else:
            path.mkdir(parents=True, exist_ok=True)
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


# (ファイル名, 説明, 起動した後の操作)。画面を足すときは、ここに 1 行足す
def several(screen):
    board(screen)
    screen.click("見本の講演")


def picker(screen):
    detail(screen)
    run(screen.pointer, "at", "990", "267")
    time.sleep(2)


def chosen(screen):
    picker(screen)
    run("osascript", "-e", 'tell application "System Events" to key code 125')
    time.sleep(1)
    run("osascript", "-e", 'tell application "System Events" to key code 36')
    time.sleep(2)


def saved(screen):
    chosen(screen)
    screen.click("保存")
    time.sleep(3)


SCREENS = [("board", "", board), ("picker", "", picker), ("chosen", "", chosen), ("saved", "", saved)]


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
