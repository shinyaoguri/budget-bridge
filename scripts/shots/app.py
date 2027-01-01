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
            "メモ.txt": "請求書番号: MIHON-001\n購入先: 見本商店\n担当: 見本係\n\n型番の控え",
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
        self.root = root = work / "研究費"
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

    def click(self, text, *offset):
        """画面の文字を探して押す。文字の無いボタンは、隣の文字の右端からの幅で押す。"""
        print(run(self.pointer, "click", text, *offset), flush=True)
        time.sleep(2)

    def context_menu(self, text):
        """画面の文字を探して右クリックする。"""
        print(run(self.pointer, "menu", text), flush=True)
        time.sleep(2)

    def scroll_down(self, text):
        """画面の文字を探し、それのある欄を下の端まで送る。"""
        print(run(self.pointer, "scroll", text), flush=True)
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


def case_menu(screen):
    board(screen)
    screen.context_menu("見本の部品")


def delete_case(screen):
    case_menu(screen)
    screen.click("削除")


def detail_bottom(screen):
    detail(screen)
    screen.scroll_down("件名")


def hidden(screen):
    """金額を隠す。ここで撮った画面に、見本の金額が 1 つも写っていないこと。"""
    screen.menu("表示", "金額を隠す")


def hidden_detail(screen):
    detail(screen)
    hidden(screen)


def hidden_edit(screen):
    hidden_detail(screen)
    screen.click("金額", 180)


def hidden_budget(screen):
    board(screen)
    hidden(screen)
    screen.menu("ファイル", "予算の名前・金額・期間を変える…")


def edited_items(screen):
    """項目の名前を打ち直してから、別の項目を消す。"""
    detail(screen)
    screen.click("担当")
    screen.tell('keystroke "a" using command down')
    screen.tell('keystroke "Staff"')
    time.sleep(1)
    # 値の右端は「−」とつながって読まれることがあるので、左の名前からの幅で押す
    screen.click("購入先", 256)


def moved_outside(screen):
    """アプリを開いたまま、ほかで間違えて動かす。1 つは無い段階へ、1 つは同じ名前の取引の中へ。"""
    board(screen)
    budget = screen.root / f"{YEAR}年度/科研費A_120万円"
    parts = f"{YEAR}-05-02_見本の部品_86000円_#消耗品"
    (budget / "80_完了" / parts).mkdir()
    (budget / "20_発注済" / parts).rename(budget / "80_完了" / parts / parts)
    (budget / f"20_発注済/{YEAR}-06-01_見本のノートPC_248000円_#設備").rename(budget / "25_受取済")
    (budget / "30_発注済み").mkdir()
    time.sleep(4)
    screen.click("確認が必要")


def new_case(screen):
    board(screen)
    # 変更前のアプリも同じ操作で撮るので、呼び替える前の名前 (#270) でも開く
    try:
        screen.menu("ファイル", "新しい取引…")
    except RuntimeError:
        screen.menu("ファイル", "新しい案件…")


def calendar(screen):
    new_case(screen)
    # 日付の欄の、打つ前の例
    screen.click("2026-12-22")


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


def about(screen):
    screen.menu("BudgetBridge", "BudgetBridge について")


def budget_stages(screen):
    """段階の設定で、1 つ目の予算を選ぶ。"""
    settings("段階")(screen)
    screen.click("これから作る予算")
    # 予算の名前は後ろのウィンドウにもあるので、文字では押せない
    screen.tell("key code 125")
    screen.tell("key code 36")
    time.sleep(2)


def hidden_settings(screen):
    hidden(screen)
    budget_stages(screen)


# (ファイル名, 説明, 起動した後の操作)。画面を足すときは、ここに 1 行足す
SCREENS = [
    ("app-summary", "すべての予算", lambda screen: None),
    ("app-board", "予算のカンバン", board),
    ("app-detail", "取引の詳細", detail),
    ("app-case-menu", "カードの右クリック", case_menu),
    ("app-delete-case", "取引を削除する前の警告", delete_case),
    ("app-detail-bottom", "取引の詳細のいちばん下", detail_bottom),
    ("app-hidden-summary", "金額を隠した、すべての予算", hidden),
    ("app-hidden-detail", "金額を隠した、取引の詳細", hidden_detail),
    ("app-hidden-edit", "金額を隠したまま、金額の欄を押した", hidden_edit),
    ("app-hidden-budget", "金額を隠した、予算の編集", hidden_budget),
    ("app-edited-items", "取引のメモの項目を直して消した後", edited_items),
    ("app-moved-outside", "ほかで間違えて動かした取引の知らせ", moved_outside),
    ("app-new-case", "新しい取引", new_case),
    ("app-calendar", "日付のカレンダー", calendar),
    ("app-new-budget", "新しい予算", lambda screen: screen.menu("ファイル", "新しい予算…")),
    ("app-edit-budget", "予算の名前・金額・期間", edit_budget),
    ("app-settings", "設定の書類", settings()),
    ("app-settings-amounts", "設定の金額の表示", settings("金額の表示")),
    ("app-settings-stages", "設定の段階 (これから作る予算)", settings("段階")),
    ("app-settings-budget-stages", "設定の段階 (1 つの予算)", budget_stages),
    ("app-settings-kinds", "設定の支出の種別", settings("支出の種別")),
    ("app-about", "BudgetBridge について", about),
    ("app-hidden-settings", "金額を隠した、設定の段階", hidden_settings),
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
