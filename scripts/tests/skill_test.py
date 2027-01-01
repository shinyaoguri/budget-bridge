#!/usr/bin/env python3
"""スマホの AI 向けのスキルのプログラム (plugins/budget-bridge/) のテスト。

アプリと名前を同じに読むことは、アプリのテストも読む見本 (Tests/Samples/) で確かめる (docs/decisions/0265)。
"""
import json
import re
import subprocess
import sys
import unittest
from decimal import Decimal
from pathlib import Path

REPO = Path(__file__).resolve().parents[2]
PLUGIN = REPO / "plugins/budget-bridge"
SCRIPT = PLUGIN / "skills/budget-bridge/scripts/case.py"
SAMPLES = REPO / "Tests/Samples"
sys.dont_write_bytecode = True
sys.path.insert(0, str(SCRIPT.parent))
import case  # noqa: E402

sample = json.loads((SAMPLES / "format-1/skill-cases.json").read_text())
TEMPLATE = sample["files"]["メモのひな形.txt"]


def drive(*paths):
    """Drive の一覧と同じ形のフォルダ。ID は、ルートからの場所にする"""
    found = {}
    for path in paths:
        parent = "root"
        for part in path.split("/"):
            here = part if parent == "root" else f"{parent}/{part}"
            found[here] = {"id": here, "title": part, "parentId": parent}
            parent = here
    return list(found.values())


BUDGET = "2026年度/科研費A_10万円"
FOLDERS = drive(f"{BUDGET}/10_(未整理)", f"{BUDGET}/20_発注済/2026-12-01_Acme 棚_300円", f"{BUDGET}/30_完了")


def request(**values):
    return {"readme": "形式: 1\n", "root": "root", "folders": FOLDERS, "place": BUDGET, "title": "Acme 電球", **values}


# 見本と同じものを作る依頼。見本の取引と同じ順
SAMPLE_REQUESTS = [
    dict(yen=500, note="色違いも見る。"),
    dict(stage="20_発注済", date="2026-12-22", title="Acme フィラメント 白 1kg", yen=12800, template=TEMPLATE,
         memo={"購入先": "Acme"}, invoiceNumbers=["0001", "0002"], note="2 回に分けて届く。"),
    dict(stage="20_発注済", date="2026-12-23", title="Acme 机", yen=[15000, 500],
         labels=["#消耗品", "展示"]),
    dict(stage="20_発注済", date="2026-12-24", title="Acme 解析ソフト", yen=18000,
         foreign={"currency": "USD", "value": "120.50"}, invoiceNumbers=["INV-0003"]),
    dict(stage="20_発注済", date="2027-01-05", title="「Acme 電球 500円」", yen=15000,
         foreign={"currency": "EUR", "value": 99}),
]


def made():
    for values in SAMPLE_REQUESTS:
        if "stage" in values:
            values = dict(values, stage=f"{BUDGET}/{values['stage']}")
        yield case.plan(request(**values))


def forms(name):
    """名前に使っている書き方"""
    fields = name.split("_")
    patterns = {
        "日付": r"\d{4}-\d\d-\d\d", "円": r"\d+円", "足し算": r"\d+円(\+\d+円)+", "ドル": r"\$\d+(\.\d+)?",
        "ほかの外貨": r"\d+(\.\d+)?[A-Z]{3}", "ラベル": r"#\S+", "いくつかのラベル": r"#\S+( #\S+)+",
    }
    return {form for form, pattern in patterns.items() for field in fields if re.fullmatch(pattern, field)}


class AppTests(unittest.TestCase):
    """アプリとの食い違い"""

    def test_見本と同じものを作る(self):
        cases = sample["meaning"]["budgets"][0]["cases"]
        self.assertEqual(len(cases), len(SAMPLE_REQUESTS))
        for plan, item in zip(made(), cases):
            self.assertEqual(plan["name"], item["folder"])
            path = f"{BUDGET}/{'10_(未整理)' if item['stage'] == '未整理' else '20_発注済'}/{item['folder']}"
            self.assertIn(path, sample["folders"])
            self.assertEqual(plan["memo"], sample["files"].get(f"{path}/メモ.txt"))

    def test_リリースしたアプリの見本にある書き方だけを使う(self):
        def git(*arguments):
            return subprocess.run(["git", "-C", REPO, "-c", "core.quotePath=false", *arguments], check=True,
                                  capture_output=True, text=True).stdout

        tags = [it for it in git("tag", "--merged", "HEAD", "--sort=-version:refname").split()
                if re.fullmatch(r"v\d+\.\d+\.\d+", it)]
        self.assertTrue(tags, "リリースのタグが無い。git fetch --tags で取得する")
        released = set()
        for path in git("ls-tree", "-r", "--name-only", tags[0], "Tests/Samples/format-1").splitlines():
            for folder in json.loads(git("show", f"{tags[0]}:{path}"))["folders"]:
                released |= forms(folder.split("/")[-1])
        used = set().union(*(forms(plan["name"]) for plan in made()))
        self.assertEqual(len(used), 6, used)
        self.assertLessEqual(used, released)

    def test_アプリの見本の取引を同じに読む(self):
        count = 0
        for path in sorted(SAMPLES.glob("format-*/*.json")):
            for budget in json.loads(path.read_text())["meaning"]["budgets"]:
                for item in budget["cases"]:
                    read, issues = case.read_case(item["folder"])
                    self.assertEqual(issues, [], item["folder"])
                    foreign = item.get("foreign")
                    self.assertEqual(
                        read,
                        {"date": item.get("date"), "title": item["title"], "labels": item["labels"],
                         "yen": case.read_yen(item["amount"]) if "amount" in item else None,
                         "foreign": case.read_foreign(foreign) if foreign else None}, item["folder"])
                    count += 1
        self.assertGreater(count, 30)

    def test_Gmailの取り込みと同じフォルダを段階とみなす(self):
        for item in json.loads((REPO / "gmail-import/tests/stages.json").read_text()):
            self.assertEqual(case.read_stage(item["folder"]) is not None, item["isStage"], item["folder"])
        for item in json.loads((REPO / "gmail-import/tests/budgets.json").read_text()):
            self.assertEqual(case.has_amount(item["folder"]), item["hasAmount"], item["folder"])

    def test_アプリが書く形式の番号に対応している(self):
        """アプリより先に、スキルを新しい形式に対応させる"""
        source = (REPO / "Sources/BudgetBridgeCore/LedgerFormat.swift").read_text()
        self.assertIn(int(re.search(r"static let current = (\d+)", source)[1]), case.FORMATS)


class NameTests(unittest.TestCase):
    def test_別の意味に読まれる名前を作らない(self):
        titles = [
            "電球 500円", "500円", "2026-12-22", "2026-12-22 電球", "20261222 電球", "電球 $5", "電球¥500", "電球 #展示",
            "#展示", "@山田", "＋送料", "~3月", "2026-02-30 電球",
        ]
        for title in titles:
            for yen in (None, 800):
                with self.subTest(title=title, yen=yen):
                    with self.assertRaises(case.Problem) as caught:
                        case.case_name(title=title, yen=yen)
                    suggested = caught.exception.extra["suggestedTitle"]
                    self.assertTrue(case.case_name(title=suggested, yen=yen))
        # 金額が無ければ、最後の番号は複製の印になりうる
        for title in ("電球のコピー", "電球 copy"):
            with self.assertRaises(case.Problem):
                case.case_name(title=title)
            self.assertTrue(case.case_name(title=title, yen=800))

    def test_紛らわしいだけの件名はそのまま使う(self):
        for item in json.loads((REPO / "scripts/tests/skill-names.json").read_text()):
            self.assertEqual(case.case_name(title=item["title"], yen=item.get("yen")), item["name"])

    def test_使えない文字を替える(self):
        self.assertEqual(case.case_name(title=" A/B:C_D\n E "), "A／B：C D E")
        for title in ("", " _ ", ".隠し", "電球\u200b", "電球" * 100):
            with self.assertRaises(case.Problem, msg=title):
                case.case_name(title=title)

    def test_値の誤りを断る(self):
        for values in (dict(yen=-1), dict(yen="500"), dict(yen=1.5), dict(yen=True), dict(yen=[]), dict(yen=10**12),
                       dict(date="2026-02-30"), dict(date="12-22"), dict(foreign={"currency": "PCS", "value": 1}),
                       dict(foreign={"currency": "USD", "value": "x"}), dict(labels=["1 2"]), dict(labels=[""])):
            with self.subTest(values), self.assertRaises(case.Problem):
                case.case_name(title="電球", **values)
        self.assertEqual(case.case_name(title="電球", yen=0), "電球_0円")
        self.assertEqual(case.read_case("電球_1.5万円")[0]["yen"], [15000])
        self.assertEqual(case.read_foreign("€1,200.50"), ("EUR", Decimal("1200.5")))


class PlaceTests(unittest.TestCase):
    def assertProblem(self, pattern, **values):
        with self.assertRaisesRegex(case.Problem, pattern) as caught:
            case.plan(request(**values))
        return caught.exception.extra

    def test_先頭の段階を選ぶ(self):
        plan = case.plan(request(yen=500))
        self.assertEqual(plan["stage"], f"{BUDGET}/10_(未整理)")
        self.assertEqual(plan["temporaryName"], "_作成中 Acme 電球_500円")
        self.assertIn("変わらない", plan["confirm"])
        self.assertIn("1,500 円減る", case.plan(request(stage=f"{BUDGET}/20_発注済", yen=[1000, 500]))["confirm"])

    def test_金額の無い取引を引く段階に作るときは知らせる(self):
        self.assertTrue(case.plan(request(stage=f"{BUDGET}/20_発注済"))["notes"])
        self.assertFalse(case.plan(request())["notes"])

    def test_段階が決まらなければ候補を返す(self):
        extra = self.assertProblem("1 つに決まりません", folders=drive("予算/10a_甲", "予算/10b_乙"), place="予算")
        self.assertEqual(extra["choices"], ["10a_甲", "10b_乙"])
        self.assertProblem("この予算にありません", stage="別の予算/20_発注済")

    def test_作れない場所を断る(self):
        self.assertProblem("一覧にありません", place="無い")
        self.assertProblem("段階が並んでいません", place="2026年度")
        self.assertProblem("段階が並んでいません", folders=drive("予算/10_検討中"), place="予算")
        self.assertProblem("管理の対象にしない", folders=drive("_古い/予算/10_甲", "_古い/予算/20_乙"), place="_古い/予算")
        self.assertTrue(case.plan(request(folders=drive("予算_5万円/10_検討中"), place="予算_5万円")))

    def test_まとまりの中の同じ名前を断る(self):
        extra = self.assertProblem("同じ名前", date="2026-12-01", title="acme 棚", yen=300)
        self.assertEqual(extra["suggestedTitle"], "acme 棚 2")
        others = drive("2026年度/B_5万円/出張/10_甲/電球_500円", "2025年度/C_5万円/10_甲/机_500円")
        self.assertProblem("同じ名前", folders=FOLDERS + others[1:], title="電球", yen=500)
        self.assertTrue(case.plan(request(folders=FOLDERS + others[1:], title="机", yen=500)))

    def test_途中で止まったものを見つける(self):
        path = f"{BUDGET}/10_(未整理)/_作成中 Acme 電球_500円"
        self.assertEqual(case.plan(request(folders=FOLDERS + drive(path)[-1:], yen=500))["unfinished"], [path])

    def test_知らない形式には作らない(self):
        for readme in (None, "", "案内だけ\n", "形式：１\r\n", "\ufeff形式: 1\n"):
            case.check_format(readme)
        for readme in ("形式: 2\n", "形式: 1\n形式: 2\n", "形式: 一\n", "形式 2\n", "案内\n\n形式: 2\n", "形式: 0\n", "形式:\n"):
            with self.subTest(readme), self.assertRaisesRegex(case.Problem, "何も作ら"):
                case.check_format(readme)


class MemoTests(unittest.TestCase):
    def test_ひな形の行を残す(self):
        self.assertEqual(case.memo_text("種別: \r\n担当： 山田\r\n\r\n文\r\n", {"種別": "a\nb"}),
                         "種別: a b\r\n担当： 山田\r\n\r\n文\r\n")
        self.assertEqual(case.memo_text("文だけ\n", {"購入先": "Acme"}), "購入先: Acme\n\n文だけ\n")
        self.assertIsNone(case.memo_text())
        self.assertIsNone(case.memo_text(None, {"購入先": " "}))

    def test_項目にならない名前を断る(self):
        for name in ("a:b", "10", "", "a\nb"):
            with self.subTest(name), self.assertRaises(case.Problem):
                case.memo_text(None, {name: "値"})

    def test_登録番号を請求書番号にしない(self):
        with self.assertRaisesRegex(case.Problem, "登録番号"):
            case.plan(request(invoiceNumbers=["T1234567890123"]))

    def test_書類の名前(self):
        names = case.document_names([
            {"name": "a.pdf", "kind": "請求書"}, {"name": "見積 1.pdf", "kind": "見積書"}, {"name": "メモ.txt"},
            {"name": "A.PDF"}, {"name": "a.pdf"}, {"name": "領収/書"}])
        self.assertEqual(names, ["請求書_a.pdf", "見積 1.pdf", "メモ 2.txt", "A.PDF", "a 2.pdf", "領収／書"])


class CheckTests(unittest.TestCase):
    def setUp(self):
        self.plan = case.plan(request(yen=500, memo={"購入先": "Acme"}, documents=[{"name": "請求書.pdf"}]))
        self.after = {
            "plan": self.plan, "case": "new", "files": ["請求書.pdf", "メモ.txt"], "memo": self.plan["memo"],
            "cases": [{"id": "new", "title": "Acme 電球_500円", "parentId": self.plan["stage"]}],
        }

    def test_結果どおりなら通す(self):
        self.assertEqual(case.check(self.after), {"ok": True, "problems": []})

    def test_違えば知らせる(self):
        new = self.after["cases"][0]
        changes = [
            dict(cases=[]), dict(cases=[dict(new, title="_作成中 Acme 電球_500円")]), dict(cases=[dict(new, parentId="x")]),
            dict(cases=[new, dict(new, id="other")]), dict(files=["メモ.txt"]), dict(files=["請求書.pdf"]),
            dict(files=self.after["files"] + ["メモ.txt"]), dict(memo="購入先: 別\n"), dict(memo=None),
        ]
        for change in changes:
            with self.subTest(change):
                self.assertFalse(case.check(dict(self.after, **change))["ok"])


class GuideTests(unittest.TestCase):
    """Muse の利用者は、説明から写した URL で `main` のファイルを直に読む"""

    ADDRESS = re.compile(r"https://raw\.githubusercontent\.com/shinyaoguri/budget-bridge/main/(\S+?)(?=[\s<]|$)")

    def sentence(self, path):
        text = (REPO / path).read_text()
        start = text.index("次の内容を「BudgetBridge」という名前の自作スキルとして保存し")
        end = "scripts/case.py"
        return text[start:text.index(end, start) + len(end)]

    def test_files_in_the_sentence_exist(self):
        paths = self.ADDRESS.findall(self.sentence("docs/ai.md"))
        self.assertEqual([Path(it).name for it in paths], ["SKILL.md", "case.py"])
        for path in paths:
            self.assertTrue((REPO / path).is_file(), path)

    def test_site_shows_the_same_sentence(self):
        self.assertEqual(self.sentence("site/index.html"), self.sentence("docs/ai.md"))


def listed(paths, files=(), page_size=3):
    """Drive の代わりに検索へ答える。1 ページに入る数を少なくして、続きのページも通す"""
    items = [dict(it, mimeType=case.FOLDER) for it in drive(*paths)]
    for path in files:
        parent, _, title = path.rpartition("/")
        items.append({"id": path, "title": title, "parentId": parent or "root", "mimeType": "application/pdf"})

    def search(query):
        parents = re.findall("parentId = '([^']+)'", query)
        found = [it for it in items if it["parentId"] in parents
                 and ("mimeType" not in query or it["mimeType"] == case.FOLDER)]
        pages = [found[at:at + page_size] for at in range(0, len(found), page_size)] or [[]]
        return [{"query": query, "page": number, "more": number < len(pages), "files": page}
                for number, page in enumerate(pages, 1)]
    return search


def status(search, *path, root="研究費", readme=None):
    """足りない一覧を返されるたびに調べて足し、答えが出るまで続ける"""
    chain = [{"id": "root", "title": root}]
    for title in path:
        parent = chain[-1]["id"]
        chain.append({"id": title if parent == "root" else f"{parent}/{title}", "title": title, "parentId": parent})
    request = {"readme": readme, "path": chain, "listings": []}
    for _ in range(10):
        result = case.status(request)
        if result["ok"]:
            return result, request
        request["listings"] += [page for query in result["next"] for page in search(query)]
    raise AssertionError("一覧が揃わない")


class StatusTests(unittest.TestCase):
    """残額と進み具合。数え方は、アプリのテストも読む例 (skill-balances.json) と見本で確かめる"""

    EXAMPLES = json.loads((REPO / "scripts/tests/skill-balances.json").read_text())

    def test_アプリと同じ残額になる(self):
        for example in self.EXAMPLES:
            with self.subTest(example["note"]):
                result, _ = status(listed(example["folders"], example.get("files", ())))
                found = [{"path": it["path"], "budget": it["budget"], "deducted": it["deducted"],
                          "notDeducted": it["notDeducted"], "considering": it["considering"],
                          "consideringUncounted": it["consideringUncounted"],
                          "uncounted": sorted({at["path"] for at in it["uncounted"]})} for it in result["budgets"]]
                self.assertEqual(found, example["budgets"])
                for it in result["budgets"]:
                    self.assertEqual(it["incomplete"], bool(it["uncounted"]))
                    self.assertEqual("【不完全】" in result["answer"], it["incomplete"])

    def test_アプリの見本と同じ残額になる(self):
        count = 0
        for path in sorted(SAMPLES.glob("format-*/*.json")):
            data = json.loads(path.read_text())
            files = [it for it in data.get("files", {})]
            result, _ = status(listed(data["folders"], files), readme=data.get("files", {}).get("はじめにお読みください.txt"))
            found = {it["path"].rpartition("/")[0] + "/" + it["name"]: it for it in result["budgets"]}
            for budget in data["meaning"]["budgets"]:
                it = found.pop(f"{budget.get('period', '')}/{budget['name']}")
                self.assertFalse(it["incomplete"] and "balance" in budget, (path.name, it["uncounted"]))
                balance = budget.get("balance")
                self.assertEqual(it["remaining"], balance and balance["remaining"])
                if balance:
                    self.assertEqual((it["deducted"], it["notDeducted"]), (balance["deducted"], balance["notDeducted"]))
                self.assertEqual(sorted((at["flow"] or "", at["name"], at["deducts"]) for at in it["stages"]),
                                 sorted((at.get("flow", ""), at["name"], at["deducts"]) for at in budget["stages"]))
                self.assertEqual(sum(at["count"] for at in it["stages"]), len(budget["cases"]))
                count += 1
            self.assertEqual(found, {}, path.name)
        self.assertGreater(count, 15)

    def test_1つの予算だけを選んでも同じ残額になる(self):
        """ほかの予算の中は調べない"""
        folders = [f"{BUDGET}/10_(検討中)/机_900円", f"{BUDGET}/20_発注済/棚_300円", f"{BUDGET}/80_完了",
                   "2026年度/別_5万円/20_発注済/椅子_700円", "2026年度/別_5万円/80_完了"]
        whole, _ = status(listed(folders))
        alone, request = status(listed(folders), *BUDGET.split("/"))
        self.assertEqual(alone["budgets"], [it for it in whole["budgets"] if it["path"] == BUDGET])
        self.assertNotIn("別_5万円", json.dumps(request, ensure_ascii=False))

    def test_読み切れていなければ残額を答えない(self):
        folders = [f"{BUDGET}/20_発注済/棚{number}_300円" for number in range(8)] + [f"{BUDGET}/80_完了"]
        _, request = status(listed(folders), *BUDGET.split("/"))
        self.assertGreater(len(request["listings"]), 4)
        for index in range(len(request["listings"])):
            part = dict(request, listings=request["listings"][:index] + request["listings"][index + 1:])
            with self.subTest(index):
                try:
                    result = case.status(part)
                except case.Problem as problem:
                    self.assertRegex(str(problem), "続きのページ")
                else:
                    self.assertFalse(result["ok"])
                    self.assertNotIn("budgets", result)

    def test_おかしな一覧では答えない(self):
        _, request = status(listed([f"{BUDGET}/20_発注済/棚_300円", f"{BUDGET}/80_完了"]), *BUDGET.split("/"))
        first = request["listings"][0]
        item = first["files"][0]
        changes = {
            "2 つ": [first],
            "変わりました": [dict(first, query=f"parentId = '{BUDGET}' or parentId = 'x'", files=[dict(item, title="20_(発注済)")])],
            "調べていない": [dict(first, query="parentId = 'x'")],
            "整数": [dict(first, page="1")],
        }
        for message, added in changes.items():
            with self.subTest(message), self.assertRaisesRegex(case.Problem, message):
                case.status(dict(request, listings=request["listings"] + added))

    def test_Driveだけで起きる置き方は不完全にする(self):
        """同じ名前の 2 つと、ショートカット"""
        search = listed([f"{BUDGET}/20_発注済/棚_300円", f"{BUDGET}/80_完了"])
        for extra in (dict(id="x", title="棚_300円", mimeType=case.FOLDER),
                      dict(id="x", title="机_900円", mimeType=case.SHORTCUT)):
            def doubled(query):
                pages = search(query)
                if f"'{BUDGET}/20_発注済'" in query and "mimeType" not in query:
                    pages[-1]["files"] = pages[-1]["files"] + [dict(extra, parentId=f"{BUDGET}/20_発注済")]
                return pages
            with self.subTest(extra["title"]):
                budget, = status(doubled, *BUDGET.split("/"))[0]["budgets"]
                self.assertEqual((budget["deducted"], budget["incomplete"]), (300, True))

    def test_予算でないフォルダと知らない形式では答えない(self):
        search = listed([f"{BUDGET}/出張/20_申請済/学会_300円", f"{BUDGET}/出張/80_精算済", "写真/春"])
        for path in ((*BUDGET.split("/"), "出張"), (*BUDGET.split("/"), "出張", "20_申請済"), ("写真",), ("_控え",)):
            with self.subTest(path), self.assertRaises(case.Problem):
                status(search, *path)
        with self.assertRaisesRegex(case.Problem, "知らない形式"):
            status(search, *BUDGET.split("/"), readme="形式: 2\n")
        budget, = status(search, *BUDGET.split("/"), readme="形式 1\n")[0]["budgets"]
        self.assertEqual((budget["remaining"], budget["incomplete"]), (99_700, True))

    def test_進み具合(self):
        folders = [f"{BUDGET}/{it}" for it in (
            "10_(検討中)/机_約900円", "10_(検討中)/2026-12-22_棚_300円_#展示", "20_見積中/a_1円", "30a_カードで注文/b_2円",
            "40a_明細待ち", "30b_発注済/c_4円", "50_事務提出済/d_8円", "90_(見送り)/e_16円")]
        result, _ = status(listed(folders), *BUDGET.split("/"))
        stages = result["budgets"][0]["stages"]
        self.assertEqual([(it["name"], it["progress"]) for it in stages], [
            ("検討中", "検討中"), ("見積中", "手続きの途中"), ("カードで注文", "手続きの途中"), ("明細待ち", "手続きの途中"),
            ("発注済", "手続きの途中"), ("事務提出済", "終わり"), ("見送り", "見送り")])
        self.assertEqual(stages[0]["cases"], ["2026-12-22、棚、300 円、#展示", "日付なし、机、約 900 円"])
        self.assertIn("残額: 99,985 円 (予算 100,000 円、引いた額 15 円)", result["answer"])
        self.assertIn("すべて買うと: 98,785 円", result["answer"])


class CommandTests(unittest.TestCase):
    def run_script(self, command, text):
        done = subprocess.run([sys.executable, SCRIPT, command], input=text, capture_output=True, text=True)
        return done.returncode, json.loads(done.stdout)

    def test_結果をJSONで返す(self):
        self.assertEqual(self.run_script("plan", json.dumps(request(yen=500)))[0], 0)
        for text in ("{", "[]", "{}", json.dumps(request(folders=[{}])), json.dumps(request(title=5))):
            code, result = self.run_script("plan", text)
            self.assertEqual((code, result["ok"]), (1, False), text)
            self.assertTrue(result["problems"])

    def test_手順書の例が動く(self):
        guide = (SCRIPT.parent.parent / "SKILL.md").read_text()
        examples = [json.loads(it) for it in re.findall(r"```json\n(.*?)```", guide, re.S)]
        self.assertEqual(len(examples), 3)
        plan = case.plan(examples[0])
        self.assertTrue(case.check(dict(examples[1], plan=plan))["ok"])
        self.assertEqual(case.status(examples[2])["next"], ["parentId = 'id-first' or parentId = 'id-ordered'"])

    def test_配布用の一覧が本体を指す(self):
        entry, = json.loads((REPO / ".claude-plugin/marketplace.json").read_text())["plugins"]
        manifest = json.loads((REPO / entry["source"] / ".claude-plugin/plugin.json").read_text())
        self.assertEqual(entry["name"], manifest["name"])
        # 版を 2 か所に書くと、片方だけが使われる
        self.assertNotIn("version", entry)
        self.assertRegex(manifest["version"], r"^\d+\.\d+\.\d+$")


if __name__ == "__main__":
    unittest.main()
