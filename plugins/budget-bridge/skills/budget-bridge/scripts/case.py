#!/usr/bin/env python3
"""取引のフォルダの名前と `メモ.txt` を作り、残額と進み具合を計算する。フォルダには触れない。

    python3 case.py plan   < 依頼.json   作る場所・名前・メモを決める
    python3 case.py check  < 結果.json   作った後に読み直したものを、plan の結果と比べる
    python3 case.py status < 一覧.json   残額と進み具合を計算する。足りない一覧があれば、次に調べるものを返す

入力と出力の形は SKILL.md にある。迷うものは推測せず、`problems` に理由を入れて返す。
名前の規則の正本は docs/folder-format.md で、アプリと同じに読むことを scripts/tests/skill_test.py が確かめる。
"""
import calendar
import json
import re
import sys
import unicodedata
from decimal import Decimal, InvalidOperation

# このプログラムが読み書きできる、フォルダの形式の番号
FORMATS = (1,)
MEMO_NAME = "メモ.txt"
# `_` で始まる名前は、アプリが数えない
UNFINISHED = "_作成中 "
MAX_DEPTH = 3
MAX_NAME_BYTES = 240
# 1 回の検索で調べるフォルダの数
MAX_PARENTS = 20
FOLDER = "application/vnd.google-apps.folder"
SHORTCUT = "application/vnd.google-apps.shortcut"
MAX_YEN = 999_999_999_999
CURRENCIES = {"USD", "EUR", "GBP", "AUD", "CAD", "CHF", "CNY", "HKD", "KRW", "SGD", "TWD"}
CURRENCY_NAMES = {"$": "USD", "ドル": "USD", "€": "EUR", "ユーロ": "EUR", "£": "GBP", "ポンド": "GBP"}
KINDS = ("見積書", "納品書", "請求書", "領収書")
KIND_WORDS = ("見積", "納品", "請求", "領収", "quotation", "estimate", "packing slip", "delivery note",
              "invoice", "receipt")
# 名前から決めきれないことのうち、金額を数えられなくなるもの
COPIED = "複製の印のように見える"
UNCLEAR_YEN = "金額かどうか決められない数字がある"
MANY_YEN = "円の金額が 2 つ以上ある"


class Problem(Exception):
    """そのままでは作れない理由。`extra` は、人に見せる候補など"""

    def __init__(self, message, **extra):
        super().__init__(message)
        self.extra = extra


# --- 名前を読む (アプリの CaseName・Stage・Amount と同じ規則) ---


def canonical(text):
    return unicodedata.normalize("NFKC", text).strip()


def key(name):
    """アプリと同じく、大文字と小文字だけの違いは同じ名前とみなす"""
    return unicodedata.normalize("NFC", name).lower()


def read_date(text):
    """`YYYY-MM-DD`。日付の形でなければ None、暦に無ければ False"""
    text = canonical(text)
    match = re.fullmatch(r"([0-9]{4})[-.]([0-9]{1,2})[-.]([0-9]{1,2})", text) \
        or re.fullmatch(r"(20[0-9]{2})([0-9]{2})([0-9]{2})", text)
    if not match:
        return None
    year, month, day = (int(it) for it in match.groups())
    if not (2000 <= year <= 2099 and 1 <= month <= 12 and 1 <= day <= calendar.monthrange(year, month)[1]):
        return False
    return f"{year}-{month:02}-{day:02}"


def read_yen(text):
    """`15000円+500円` を [15000, 500] にする。円の金額でなければ None"""
    parts = []
    for term in canonical(text).split("+"):
        match = re.fullmatch(r"約?(¥)?([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(\.[0-9]+)?(万)?(円)?", term.strip())
        if not match or not (match[1] or match[5]) or len(match[2]) > 15:
            return None
        yen = Decimal(match[2].replace(",", "") + (match[3] or "")) * (10_000 if match[4] else 1)
        if yen != int(yen) or yen > MAX_YEN:
            return None
        parts.append(int(yen))
    return parts if len(parts) <= 20 else None


def read_foreign(text):
    number = r"((?:[0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.[0-9]+)?)"
    text = canonical(text)
    match = re.fullmatch(r"([$€£])" + number, text)
    unit, value = (match[1], match[2]) if match else (None, None)
    if not match:
        match = re.fullmatch(number + r" ?([A-Za-z]{3}|ドル|ユーロ|ポンド)", text)
        if not match:
            return None
        value, unit = match[1], match[2].upper()
    currency = CURRENCY_NAMES.get(unit, unit)
    return (currency, Decimal(value.replace(",", ""))) if currency in CURRENCIES and len(value) <= 18 else None


def read_label(word):
    return word[1:] if len(word) > 1 and word[0] in "#＃" else None


def only(values):
    """1 つに決まるときだけ、その値"""
    return values[0] if len(values) == 1 else None


def read_case(folder_name):
    """取引の名前を、項目と、決めきれない理由に分ける"""
    name = unicodedata.normalize("NFC", folder_name)
    found = {"date": None, "yen": [], "foreign": [], "labels": []}
    issues = []

    def take_date(text):
        date = read_date(text)
        if found["date"] or not date:
            return False
        found["date"] = date
        return True

    def take_money(text):
        yen, foreign = read_yen(text), read_foreign(text)
        if yen is not None:
            found["yen"].append(yen)
        elif foreign:
            found["foreign"].append(foreign)
        return yen is not None or foreign is not None

    def tokens(text):
        return [it.strip() for it in re.split("[_＿]", text) if it.strip()]

    # 複製の印。番号だけの印は、金額の後ろにあるときだけ印とみなす
    copied = re.search(r"(?:のコピー(?: ?[0-9]+)?| copy(?: [0-9]+)?)$", name)
    if not copied:
        copied = re.search(r"(?: ?\([0-9]+\)| [0-9]+)$", name)
        before = tokens(name[:copied.start()])[-1:] if copied else []
        if not before or read_yen(before[0].split()[-1]) is None:
            copied = None
    if copied:
        issues.append(COPIED)
        name = name[:copied.start()]

    titles = []
    for token in tokens(name):
        labels = [read_label(word) for word in token.split()]
        if take_date(token) or take_money(token):
            continue
        if all(labels):
            found["labels"] += labels
        else:
            titles.append(token)

    if titles:
        words = titles[0].split(None, 1)
        if len(words) == 2 and take_date(words[0]):
            titles[0] = words[1]
        rest, tail = titles[-1], []
        while len(rest.split()) > 1:
            before, word = rest.rsplit(None, 1)
            label = read_label(word)
            if label and not re.fullmatch("[0-9]+", canonical(label)):
                tail.insert(0, label)
            elif not take_money(word):
                break
            rest = before
        found["labels"] += tail
        mark = max(rest.rfind("¥"), rest.rfind("￥"))
        if mark > 0 and read_yen(rest[mark:]) is not None:
            found["yen"].append(read_yen(rest[mark:]))
            rest = rest[:mark].strip()
        titles[-1] = rest
        if read_date(titles[0].split()[0]) is False:
            issues.append("暦に無い日付がある")
        last = canonical(titles[-1])
        if len(titles) > 1 and not found["yen"] and re.fullmatch(r"約?¥?[0-9,.+円万]+", last) \
                and len(re.findall("[0-9]", last)) >= 3:
            issues.append(UNCLEAR_YEN)
        if any(canonical(it)[:1] in tuple("@!=%&+~") for it in titles):
            issues.append("`@` `!` `=` `%` `&` `+` `~` で始まっている")
    else:
        issues.append("件名が無い")
    if len(found["yen"]) > 1:
        issues.append(MANY_YEN)
    if len(found["foreign"]) > 1:
        issues.append("外貨の金額が 2 つ以上ある")
    return {
        "date": found["date"], "title": "_".join(titles), "yen": only(found["yen"]),
        "foreign": only(found["foreign"]), "labels": found["labels"],
    }, issues


def read_stage(folder_name):
    """`{number, branch, name, deducts}`。段階でなければ None"""
    match = re.fullmatch(
        r"([1-9][0-9])(?:([a-z])(?=_))?(?:[_ ]|[-.](?![0-9])|(?![-.年月日円万個枚回本件%0-9]))(.*)", canonical(folder_name))
    name = match[3].strip() if match else ""
    if not name:
        return None
    deducts = True
    while True:
        inner = inside(name)
        if not inner:
            break
        name, deducts = inner, False
    return {"number": int(match[1]), "branch": match[2], "name": name, "deducts": deducts}


def inside(name):
    """全体を囲むかっこの中。`(甲)(乙)` のように、全体を囲んでいなければ None"""
    if name[:1] != "(" or name[-1:] != ")":
        return None
    depth = 0
    for character in name[:-1]:
        depth += {"(": 1, ")": -1}.get(character, 0)
        if depth == 0:
            return None
    return name[1:-1].strip() if depth == 1 else None


def read_budget(folder_name):
    """予算の名前と金額。最後に金額が付いていなければ、金額は None"""
    whole = unicodedata.normalize("NFC", folder_name).strip()
    tokens = [it.strip() for it in re.split("[_＿]", whole) if it.strip()]
    if len(tokens) > 1 and read_yen(tokens[-1]) is not None:
        return "_".join(tokens[:-1]), sum(read_yen(tokens[-1]))
    words = tokens[-1].rsplit(None, 1) if tokens else []
    if len(words) == 2 and read_yen(words[1]) is not None:
        return "_".join(tokens[:-1] + [words[0]]), sum(read_yen(words[1]))
    return whole, None


def has_amount(folder_name):
    return read_budget(folder_name)[1] is not None


def is_excluded(name):
    """`_` で始まるものは、管理の対象にしない"""
    return name[:1] in ("_", "＿")


# --- 名前とメモを作る ---


def case_name(date=None, title="", yen=None, foreign=None, labels=()):
    title = " ".join(unicodedata.normalize("NFC", title or "").split())
    # `_` は項目の区切り。ほかは Mac のフォルダの名前に使えないか、違って見える
    for old, new in {"_": " ", "＿": " ", "/": "／", ":": "：", "\\": "＼"}.items():
        title = title.replace(old, new)
    title = " ".join(title.split())
    if not title:
        raise Problem("件名がありません")
    if title.startswith("."):
        raise Problem("件名を `.` で始めると、隠しフォルダになります")

    fields = []
    if date:
        date_text = read_date(date)
        if not date_text:
            raise Problem(f"日付を `2026-12-22` の形にしてください: {date}")
        fields.append(date_text)
        date = date_text
    fields.append(title)
    if foreign:
        try:
            foreign = (str(foreign["currency"]).upper(), Decimal(str(foreign["value"])))
        except (KeyError, TypeError, InvalidOperation):
            raise Problem("外貨は、通貨と金額で書いてください")
        value = f"{foreign[1]:f}"
        value = value.rstrip("0").rstrip(".") if "." in value else value
        fields.append(f"${value}" if foreign[0] == "USD" else f"{value}{foreign[0]}")
    if yen is not None:
        yen = yen if isinstance(yen, list) else [yen]
        if not yen or not all(type(it) is int and 0 <= it <= MAX_YEN for it in yen):
            raise Problem("円の金額は、0 以上の整数で書いてください")
        fields.append("+".join(f"{it}円" for it in yen))
    labels = [it.lstrip("#＃") for it in labels or ()]
    if labels:
        fields.append(" ".join(f"#{it}" for it in labels))

    name = "_".join(fields)
    if any(unicodedata.category(it) in ("Cc", "Cf", "Zl", "Zp") for it in name):
        raise Problem("名前に、見えない文字があります")
    if len(name.encode()) > MAX_NAME_BYTES:
        raise Problem("名前が長すぎます。件名を短くしてください")
    # 書いた名前が、アプリに別の意味で読まれないか
    wanted = {"date": date or None, "title": title, "yen": yen, "foreign": foreign or None, "labels": labels}
    read, issues = read_case(name)
    if issues or read != wanted:
        # 囲んでも、空白の後の `#` はラベルと読まれる
        quoted = "「" + re.sub(r"(^|\s)[#＃]+", r"\1No.", title) + "」"
        reason = "、".join(issues) or "件名か値の一部が、日付・金額・ラベルとして読まれます"
        raise Problem(f"名前が別の意味に読まれます ({reason}): {name}", suggestedTitle=quoted)
    return name


def item_name(line):
    """メモの `項目: 値` の行の項目名。項目でなければ None"""
    match = re.match(r"([^:：]*)[:：](.*)", line)
    name = match[1].strip(" \t　\ufeff") if match else ""
    if not name or re.fullmatch("[0-9]+", name) or match[2].startswith("//"):
        return None
    return name


def memo_text(template=None, items=None, body=""):
    """ひな形に項目と文章を足す。ひな形にある行は、値を入れるところのほかは変えない"""
    template = template or ""
    newline = "\r\n" if "\r\n" in template else "\n"
    lines = template.replace("\r\n", "\n").split("\n") if template else []
    if lines and lines[-1] == "":
        lines.pop()
    blank = next((index for index, line in enumerate(lines) if not line.strip()), len(lines))
    head, rest = lines[:blank], lines[blank + 1:]
    if not any(item_name(line) for line in head):
        head, rest = [], lines
    for name, value in (items or {}).items():
        value = " ".join(str(value).split())
        if item_name(f"{name}: ") != name or "\n" in name:
            raise Problem(f"メモの項目の名前に使えません: {name}")
        if not value:
            continue
        index = next((index for index, line in enumerate(head) if item_name(line) == name), None)
        if index is None:
            head.append(f"{name}: {value}")
        else:
            prefix = re.match(r"[^:：]*[:：]", head[index])[0]
            head[index] = f"{prefix} {value}"
    body = (body or "").strip()
    if body:
        rest = rest + ([""] if any(it.strip() for it in rest) else []) + body.splitlines()
    text = head + ([""] if head and rest else []) + rest
    return newline.join(text) + newline if any(it.strip() for it in text) else None


def document_names(documents):
    used, names = {key(MEMO_NAME)}, []
    for document in documents or ():
        name = document["name"].strip().lstrip(".")
        for old, new in {"/": "／", ":": "：", "\\": "＼"}.items():
            name = name.replace(old, new)
        kind = document.get("kind")
        if kind and kind not in KINDS:
            raise Problem(f"書類の種類は {'・'.join(KINDS)} のどれかです: {kind}")
        if kind and not any(word in canonical(name).lower() for word in KIND_WORDS):
            name = f"{kind}_{name}"
        stem, dot, suffix = name.rpartition(".")
        if not stem:
            stem, dot, suffix = name, "", ""
        candidate, number = name, 2
        while key(candidate) in used:
            candidate, number = f"{stem} {number}{dot}{suffix}", number + 1
        used.add(key(candidate))
        names.append(candidate)
    return names


# --- 作る場所を確かめる ---


def read_format(readme):
    """フォルダの形式の番号。読み取れなければ None。ファイルか番号が無ければ、番号を付ける前の形式 1"""
    lines = (readme or "").lstrip("\ufeff").splitlines()
    blank = next((index for index, line in enumerate(lines) if not line.strip()), len(lines))
    values = {canonical(re.split("[:：]", line, maxsplit=1)[1])
              for line in lines[:blank] if canonical(item_name(line) or "") == "形式"}
    if not values:
        looks = any(re.match("形式[0-9]", re.sub(r"[\W_]", "", canonical(line))) for line in lines)
        return None if looks else 1
    number = values.pop()
    return int(number) if not values and re.fullmatch("[0-9]+", number) and int(number) > 0 else None


def check_format(readme):
    """知らない形式のフォルダには書かない"""
    number = read_format(readme)
    if number is None:
        raise Problem("フォルダの形式の番号を読み取れません。何も作らないでください")
    if number not in FORMATS:
        raise Problem(f"このスキルの知らない形式 ({number}) です。何も作らず、スキルの更新を案内してください")


def place_of(request):
    """作る先の段階と、名前を重ねてはいけない取引"""
    folders = {it["id"]: it for it in request["folders"]}
    root, place = request["root"], request["place"]
    if place != root and place not in folders:
        raise Problem("予算のフォルダが、一覧にありません")
    path, here = [], place
    while here != root:
        if here not in folders or len(path) > MAX_DEPTH:
            raise Problem("予算のフォルダが、ルートの中の 3 階層までにありません")
        path.insert(0, folders[here])
        here = folders[here]["parentId"]
    if any(is_excluded(it["title"]) for it in path):
        raise Problem("名前が `_` で始まる、管理の対象にしないフォルダの中です")

    stages = [dict(read_stage(it["title"]), id=it["id"], title=it["title"])
              for it in folders.values() if it["parentId"] == place and read_stage(it["title"])]
    named = [it for it in path if has_amount(it["title"])]
    if len(stages) < 2 and not (stages and path and path[-1] in named):
        raise Problem("このフォルダには、段階が並んでいません。予算か、その中の流れのフォルダを選んでください")
    choices = stages
    if request.get("stage"):
        choices = [it for it in stages if it["id"] == request["stage"]]
        if not choices:
            raise Problem("選んだ段階が、この予算にありません", choices=[it["title"] for it in stages])
    else:
        first = min(it["number"] for it in stages)
        choices = [it for it in stages if it["number"] == first]
    if len(choices) > 1:
        raise Problem("作る先の段階が 1 つに決まりません。どれにするかを人に聞いてください",
                      choices=[it["title"] for it in choices])

    # 取引の名前は、予算の 1 つ上 (まとまり) の中で重ねない
    budget = named[0] if named else (path[-1] if path else None)
    area = budget["parentId"] if budget else root

    def is_in_area(folder):
        for _ in range(MAX_DEPTH + 3):
            if folder["parentId"] == area:
                return True
            if folder["parentId"] not in folders:
                return False
            folder = folders[folder["parentId"]]
        return False

    cases = [it for it in folders.values()
             if it["parentId"] in folders and read_stage(folders[it["parentId"]]["title"]) and is_in_area(it)]
    return "/".join(it["title"] for it in path), choices[0], cases


def plan(request):
    for name in ("readme", "root", "folders", "place", "title"):
        if name not in request:
            raise Problem(f"`{name}` がありません")
    check_format(request["readme"])
    place, stage, cases = place_of(request)
    values = {it: request.get(it) for it in ("date", "title", "yen", "foreign", "labels")}
    name = case_name(**values)
    taken = {key(it["title"]) for it in cases}
    if key(name) in taken:
        for number in range(2, 100):
            title = f"{values['title']} {number}"
            if key(case_name(**dict(values, title=title))) not in taken:
                raise Problem(f"同じ名前の取引があります: {name}。同じものなら作らず、別のものなら件名を変えてください",
                              suggestedTitle=title)
        raise Problem(f"同じ名前の取引があります: {name}")

    items = dict(request.get("memo") or {})
    numbers = [str(it).strip() for it in request.get("invoiceNumbers") or ()]
    if any(re.fullmatch("[Tt][0-9]{13}", canonical(it).replace("-", "")) for it in numbers):
        raise Problem("`T` と数字 13 桁は、請求書番号ではなく事業者の登録番号です")
    if numbers:
        items["請求書番号"] = "、".join(numbers)
    memo = memo_text(request.get("template"), items, request.get("note"))
    documents = document_names(request.get("documents"))

    notes = []
    if stage["deducts"] and request.get("yen") is None:
        notes.append("残額から引く段階なので、金額を入れるまで、アプリの残額は不完全と出ます")
    effect = f"{sum(read_case(name)[0]['yen'] or [0]):,} 円減る" if stage["deducts"] else "変わらない"
    confirm = [f"場所: {place + '/' if place else ''}{stage['title']}", f"名前: {name}", f"残額: {effect}"]
    if memo:
        confirm.append("メモ:\n" + "\n".join("  " + line for line in memo.splitlines()))
    if documents:
        confirm.append("書類: " + "、".join(documents))
    unfinished = [it["id"] for it in cases if it["parentId"] == stage["id"] and key(it["title"]) == key(UNFINISHED + name)]
    return {
        "ok": True, "stage": stage["id"], "name": name, "temporaryName": UNFINISHED + name, "memo": memo,
        "documents": documents, "unfinished": unfinished, "notes": notes, "confirm": "\n".join(confirm + notes),
    }


def check(request):
    """作った後に読み直したものが、`plan` の結果どおりか"""
    wanted = request["plan"]
    problems = []
    siblings = [it for it in request["cases"] if it["parentId"] == wanted["stage"]]
    named = [it for it in siblings if key(it["title"]) == key(wanted["name"])]
    if [it["id"] for it in named] != [request["case"]]:
        found = "、".join(it["title"] for it in siblings if it["id"] == request["case"]) or "見つからない"
        problems.append(f"段階の中に「{wanted['name']}」が 1 つだけある、になっていません (作ったもの: {found})")
    files = [key(it) for it in request["files"]]
    for name in wanted["documents"] + ([MEMO_NAME] if wanted["memo"] else []):
        if files.count(key(name)) != 1:
            problems.append(f"取引の中の「{name}」が {files.count(key(name))} 個あります")

    def lines(text):
        return [it.rstrip() for it in (text or "").strip().splitlines()]

    if wanted["memo"] and lines(request.get("memo")) != lines(wanted["memo"]):
        problems.append("メモの中身が違います")
    return {"ok": not problems, "problems": problems}


# --- 残額と進み具合を計算する (アプリの LedgerReader・Balance・StageOrder と同じ規則) ---


class Tree:
    """Drive の一覧から作る、フォルダの木。まだ一覧の無いフォルダを見ようとしたら、`missing` に残す"""

    def __init__(self, listings):
        self.items, self.full, self.folders_only = {}, set(), set()
        self.missing, self.missing_inside = [], []
        pages = {}
        for listing in listings:
            query, page, more = listing["query"], listing["page"], listing["more"]
            parents = re.findall(r"parentId = '([^']+)'", query)
            if not parents or type(page) is not int or type(more) is not bool:
                raise Problem("一覧の `query` は返したものをそのまま、`page` は 1 からの整数、`more` は true か false で書いてください")
            if page in pages.setdefault(query, {}):
                raise Problem(f"同じ一覧の {page} ページ目が 2 つあります: {query}")
            pages[query][page] = more
            (self.folders_only if "mimeType" in query else self.full).update(parents)
            for item in listing["files"]:
                item = {it: item[it] for it in ("id", "title", "parentId", "mimeType")}
                if item["parentId"] not in parents:
                    raise Problem(f"一覧に、調べていないフォルダの中のものがあります: {item['title']}")
                if self.items.setdefault(item["id"], item) != item:
                    raise Problem(f"調べている間に、名前か場所が変わりました。一覧を空にして、初めからやり直してください: {item['title']}")
        for query, found in pages.items():
            if sorted(found) != list(range(1, len(found) + 1)) or [found[it] for it in sorted(found)] \
                    != [True] * (len(found) - 1) + [False]:
                raise Problem(f"一覧の続きのページが足りません。最後のページまで取ってください: {query}")
        self.by_parent = {}
        for item in sorted(self.items.values(), key=lambda it: (key(it["title"]), it["id"])):
            # アプリは隠しファイルを見ない
            if not item["title"].startswith("."):
                self.by_parent.setdefault(item["parentId"], []).append(item)

    def children(self, item):
        # 対象外のものの中は使わない。調べ始めるフォルダだけは、名前に関わらず見る
        if item["mimeType"] != FOLDER or ("parentId" in item and is_excluded(item["title"])):
            return []
        if item["id"] not in self.full and item["id"] not in self.missing:
            self.missing.append(item["id"])
        return self.by_parent.get(item["id"], [])

    def folders(self, item):
        return [it for it in self.children(item) if is_folder(it)]

    def folders_inside(self, case):
        """取引の中のフォルダ。取引の中の書類は、残額に関わらないので調べない"""
        if case["mimeType"] == FOLDER and case["id"] not in self.full | self.folders_only:
            self.missing_inside.append(case["id"])
        return [it for it in self.by_parent.get(case["id"], []) if is_folder(it)]

    def next(self):
        """次に調べる検索。段階と取引がすべて分かってから、取引の中を調べる"""
        parents, suffix = self.missing, ""
        if not parents:
            parents, suffix = self.missing_inside, f" and mimeType = '{FOLDER}'"
        for start in range(0, len(parents), MAX_PARENTS):
            query = " or ".join(f"parentId = '{it}'" for it in parents[start:start + MAX_PARENTS])
            yield f"({query}){suffix}" if suffix else query


def is_folder(item):
    """ショートカットの先がフォルダかは、一覧からは分からない。名前が段階か取引なら、フォルダとみなす"""
    if item["mimeType"] == SHORTCUT:
        return read_stage(item["title"]) is not None or is_named_like_case(item)
    return item["mimeType"] == FOLDER


def is_named_like_case(item):
    read = read_case(item["title"])[0]
    return any(read[it] is not None for it in ("date", "yen", "foreign"))


def is_document(name):
    name = "".join(canonical(name).lower().split())
    return any(word.replace(" ", "") in name for word in KIND_WORDS)


def is_unclosed(name):
    return (name[:1] == "(" or name[-1:] == ")") and name.count("(") != name.count(")")


class Reader:
    """アプリと同じ規則で、予算・段階・取引を見つける。決めきれないものは `uncertain` に理由を残す"""

    def __init__(self, tree, root_title):
        self.tree, self.root_title = tree, root_title
        self.budgets, self.uncertain = {}, []

    def doubt(self, path, reason):
        self.uncertain.append((path, reason))

    def doubt_twins(self, items, path):
        """Drive では同じ名前を並べられるが、Mac では片方の名前が変わって見える"""
        titles = [it["title"] for it in items]
        for title in sorted({it for it in titles if titles.count(it) > 1}):
            self.doubt(path + (title,), "同じ場所に同じ名前のものが 2 つ以上あり、アプリでどう数えるか決められない")

    def visit(self, item, path):
        folders = [it for it in self.tree.folders(item) if not is_excluded(it["title"])]
        self.doubt_twins(folders, path)
        stages = [it for it in folders if read_stage(it["title"])]
        holds_stages = len(stages) >= 2 or (len(stages) == 1 and has_amount(item["title"]))
        if holds_stages:
            self.read_stages(stages, path)
        elif stages:
            self.doubt(path, "段階が 1 つしか無い")
        relevant = bool(stages)
        for folder in folders:
            if read_stage(folder["title"]):
                continue
            child = path + (folder["title"],)
            if holds_stages and self.looks_like_stage(folder) and not self.holds_flow(folder, len(child)):
                self.doubt(child, "段階らしいが、2 桁の番号で始まっていない")
            elif len(path) < MAX_DEPTH and self.visit(folder, child):
                pass
            elif self.looks_like_case(folder):
                self.doubt(child, "段階に入っていない取引がある")
            else:
                continue
            relevant = True
        return relevant

    def read_stages(self, stages, path):
        budget, flow = self.budget_at(path)
        for folder in stages:
            stage = read_stage(folder["title"])
            stage = (stage["number"], stage["branch"], stage["name"], stage["deducts"])
            stage_path = path + (folder["title"],)
            budget["stages"].append((flow, stage))
            if folder["mimeType"] == SHORTCUT:
                self.doubt(stage_path, "ショートカットの先は読めない")
            if is_unclosed(stage[2]):
                self.doubt(stage_path, "段階の名前のかっこが、片方だけになっている")
            children = [it for it in self.tree.children(folder) if not is_excluded(it["title"])]
            self.doubt_twins([it for it in children if is_folder(it)], stage_path)
            titles = set()
            for child in children:
                child_path = stage_path + (child["title"],)
                if child["mimeType"] == SHORTCUT:
                    self.doubt(child_path, "ショートカットの先は読めない")
                elif child["mimeType"] != FOLDER:
                    self.doubt(child_path, "段階の直下に、書類がそのまま置かれている")
                elif child["title"] not in titles:
                    titles.add(child["title"])
                    self.read_one(child, child_path, budget, flow, stage)

    def read_one(self, folder, path, budget, flow, stage):
        read, issues = read_case(folder["title"])
        reasons = [it for it in issues if it in (COPIED, UNCLEAR_YEN, MANY_YEN)]
        yen = None if reasons or read["yen"] is None else sum(read["yen"])
        budget["cases"].append(dict(read, yen=yen, folder=folder["title"], flow=flow, stage=stage))
        if yen is None and stage[3]:
            self.doubt(path, "、".join(reasons) or "円の金額が無い")
        for inner in self.tree.folders_inside(folder):
            if is_excluded(inner["title"]):
                continue
            read, issues = read_case(inner["title"])
            if key(inner["title"]) == key(folder["title"]) or read["yen"] or read["foreign"] or MANY_YEN in issues:
                self.doubt(path + (inner["title"],), "取引の中に、別の取引らしいフォルダがある")

    def budget_at(self, path):
        """段階の並ぶフォルダから上へたどり、最初に金額の付いたフォルダ。無ければ、段階の並ぶフォルダ自身"""
        def title(at):
            return at[-1] if at else self.root_title

        at = path
        while at and not has_amount(title(at)):
            at = at[:-1]
        if not has_amount(title(at)):
            at = path
        name, amount = read_budget(title(at))
        budget = self.budgets.setdefault(at, {"path": at, "name": name, "amount": amount, "stages": [], "cases": []})
        return budget, " > ".join(path[len(at):]) or None

    def looks_like_stage(self, folder):
        folders = self.tree.folders(folder)
        return not any(read_stage(it["title"]) for it in folders) and any(self.looks_like_case(it) for it in folders)

    def looks_like_case(self, folder):
        return is_named_like_case(folder) or any(
            not is_folder(it) and is_document(it["title"]) for it in self.tree.children(folder))

    def holds_flow(self, folder, depth):
        if depth >= MAX_DEPTH:
            return False
        for child in self.tree.folders(folder):
            if is_excluded(child["title"]) or is_named_like_case(child):
                continue
            stages = [it for it in self.tree.folders(child) if not is_excluded(it["title"]) and read_stage(it["title"])]
            if len(stages) >= 2 and any(
                    not is_excluded(it["title"]) and is_named_like_case(it)
                    for stage in stages for it in self.tree.folders(stage)):
                return True
            if self.holds_flow(child, depth + 1):
                return True
        return False


def stage_order(stages):
    """1 つの流れの段階を進む順に並べ、それぞれの次の段階と一緒に返す。枝は、次の共通の段階で合流する"""
    sections, fork = [], {}
    for number in sorted({it[0] for it in stages}):
        same = sorted({it for it in stages if it[0] == number}, key=lambda it: (it[2], not it[3]))
        common = [it for it in same if it[1] is None]
        if common:
            if fork:
                sections.append((True, [fork[it] for it in sorted(fork)]))
                fork = {}
            sections.append((False, [[common]]))
        for branch in sorted({it[1] for it in same if it[1]}):
            fork.setdefault(branch, []).append([it for it in same if it[1] == branch])
    if fork:
        sections.append((True, [fork[it] for it in sorted(fork)]))

    following, entrance = {}, []
    for is_fork, paths in reversed(sections):
        for path in paths:
            for step, after in zip(path, path[1:] + [entrance]):
                following.update((stage, after) for stage in step)
        first = [stage for path in paths for stage in path[0]]
        # 枝が 1 本だけなら、通らずに先へ進める
        entrance = first + entrance if is_fork and len(paths) == 1 else first
    return [stage for _, paths in sections for path in paths for step in path for stage in step], following


def progress_of(stages):
    """段階ごとの進み具合。並びと、残額から引くかどうかだけで決める"""
    order, following = stage_order(stages)
    leads, found = set(), {}
    for stage in reversed(order):
        if any(it[3] or it in leads for it in following[stage]):
            leads.add(stage)
        found[stage] = {(False, True): "検討中", (True, True): "手続きの途中", (True, False): "終わり",
                        (False, False): "見送り"}[stage[3], stage in leads]
    return {stage: found[stage] for stage in order}


def total(cases):
    """金額の合計と、金額が無いか決めきれずに足していない数"""
    yen = [it["yen"] for it in cases if it["yen"] is not None]
    return sum(yen), len(cases) - len(yen)


def describe(case):
    yen = "金額なし" if case["yen"] is None else f"{case['yen']:,} 円"
    if case["yen"] is not None and re.search(r"(?:^|[_\s+])約¥?[0-9]", canonical(case["folder"])):
        yen = "約 " + yen
    return "、".join([case["date"] or "日付なし", case["title"] or case["folder"], yen] + [f"#{it}" for it in case["labels"]])


def budget_status(budget, uncertain, format_known):
    """1 つの予算の残額と進み具合。数はここで計算し、`answer` に人へ見せる文を入れる"""
    path = budget["path"]
    reasons = [(at, reason) for at, reason in uncertain if at[:len(path)] == path]
    stages, considering = [], []
    for flow in dict.fromkeys(it[0] for it in budget["stages"]):
        for stage, progress in progress_of([it[1] for it in budget["stages"] if it[0] == flow]).items():
            cases = [it for it in budget["cases"] if (it["flow"], it["stage"]) == (flow, stage)]
            cases.sort(key=lambda it: (it["date"] is None, it["date"] or "", it["title"]))
            yen, uncounted = total(cases)
            considering += cases if progress == "検討中" else []
            stages.append({"flow": flow, "name": stage[2], "deducts": stage[3], "progress": progress, "count": len(cases),
                           "yen": yen, "uncounted": uncounted, "cases": [describe(it) for it in cases]})
    deducted, _ = total([it for it in budget["cases"] if it["stage"][3]])
    not_deducted, _ = total([it for it in budget["cases"] if not it["stage"][3]])
    planned, planned_uncounted = total(considering)
    incomplete = bool(reasons) or not format_known
    status = {
        "path": "/".join(path), "name": budget["name"], "budget": budget["amount"], "deducted": deducted,
        "notDeducted": not_deducted, "considering": planned, "consideringUncounted": planned_uncounted,
        "remaining": None, "incomplete": incomplete, "stages": stages,
        "uncounted": [{"path": "/".join(at), "reason": reason} for at, reason in reasons],
    }

    lines = [budget["name"] + (f" ({path[-2]})" if len(path) > 1 else "")]
    if budget["amount"] is None:
        lines.append("残額: 予算の名前に金額が無いので、計算できません")
    else:
        remaining = status["remaining"] = budget["amount"] - deducted
        mark = "【不完全】" if incomplete else ""
        over = "。予算を超えています" if remaining < 0 else ""
        lines.append(f"残額: {mark}{remaining:,} 円 (予算 {budget['amount']:,} 円、引いた額 {deducted:,} 円{over})")
        if considering:
            rest = f"。金額の決まらない {planned_uncounted} 件は含まない" if planned_uncounted else ""
            lines.append(f"検討中のものをすべて買うと: {remaining - planned:,} 円{rest}")
    if incomplete:
        lines.append("決めきれないものがあります:" if budget["amount"] is None else
                     "決めきれないものがあるので、残額は正しくないかもしれません:")
        lines += [f"- {'/'.join(at[len(path):]) or budget['name']}: {reason}" for at, reason in reasons[:10]]
        if len(reasons) > 10:
            lines.append(f"- ほか {len(reasons) - 10} 件")
        if not format_known:
            lines.append("- フォルダの形式の番号を読み取れない")
    lines.append("段階ごと:")
    for it in stages:
        name = f"{it['flow']} > {it['name']}" if it["flow"] else it["name"]
        uncounted = f"、ほかに金額の決まらないもの {it['uncounted']} 件" if it["uncounted"] else ""
        lines.append(f"- {name}: {it['count']} 件、{it['yen']:,} 円{uncounted}"
                     + ("" if it["deducts"] else " (残額から引かない)"))
    status["answer"] = "\n".join(lines)
    return status


def status(request):
    for name in ("readme", "path", "listings"):
        if name not in request:
            raise Problem(f"`{name}` がありません")
    number = read_format(request["readme"])
    if number is not None and number not in FORMATS:
        raise Problem(f"このスキルの知らない形式 ({number}) です。残額を答えず、スキルの更新を案内してください")
    path = request["path"]
    if not path or any(child["parentId"] != parent["id"] for parent, child in zip(path, path[1:])):
        raise Problem("`path` には、ルートから調べるフォルダまでを、上から順にすべて入れてください")
    titles = tuple(it["title"] for it in path[1:])
    if len(titles) > MAX_DEPTH or any(is_excluded(it) for it in titles) or any(read_stage(it) for it in titles):
        raise Problem("予算のフォルダではありません。予算か、予算の並ぶまとまりのフォルダを選んでください")
    if not has_amount(path[-1]["title"]) and any(has_amount(it["title"]) for it in path[:-1]):
        raise Problem("予算の中のフォルダです。残額は予算ごとに計算するので、予算のフォルダを選んでください")

    tree = Tree(request["listings"])
    reader = Reader(tree, path[0]["title"])
    reader.visit({"id": path[-1]["id"], "title": path[-1]["title"], "mimeType": FOLDER}, titles)
    queries = list(tree.next())
    if queries:
        return {"ok": False, "next": queries,
                "problems": ["まだ答えられません。`next` の検索をすべて行い、結果を `listings` に足して、もう一度実行してください"]}
    if not reader.budgets:
        raise Problem("予算が見つかりません。段階の並ぶフォルダがあるかを、人に確かめてください")
    budgets = [budget_status(it, reader.uncertain, number is not None) for it in reader.budgets.values()]
    return {"ok": True, "answer": "\n\n".join(it.pop("answer") for it in budgets), "budgets": budgets}


def main():
    commands = {"plan": plan, "check": check, "status": status}
    if len(sys.argv) != 2 or sys.argv[1] not in commands:
        sys.exit("使い方: case.py plan | check | status  (JSON を標準入力に渡す)")
    try:
        result = commands[sys.argv[1]](json.load(sys.stdin))
    except Problem as problem:
        result = dict(problem.extra, ok=False, problems=[str(problem)])
    except (KeyError, TypeError, AttributeError, ValueError) as error:
        result = {"ok": False, "problems": [f"入力の形が違います ({type(error).__name__}: {error})。SKILL.md の例に合わせてください"]}
    print(json.dumps(result, ensure_ascii=False, indent=2))
    sys.exit(0 if result["ok"] else 1)


if __name__ == "__main__":
    main()
