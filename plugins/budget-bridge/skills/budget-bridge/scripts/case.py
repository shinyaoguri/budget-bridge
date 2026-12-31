#!/usr/bin/env python3
"""案件のフォルダの名前と `メモ.txt` を作り、作ってよいかを確かめる。フォルダには触れない。

    python3 case.py plan  < 依頼.json   作る場所・名前・メモを決める
    python3 case.py check < 結果.json   作った後に読み直したものを、plan の結果と比べる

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
MAX_YEN = 999_999_999_999
CURRENCIES = {"USD", "EUR", "GBP", "AUD", "CAD", "CHF", "CNY", "HKD", "KRW", "SGD", "TWD"}
CURRENCY_NAMES = {"$": "USD", "ドル": "USD", "€": "EUR", "ユーロ": "EUR", "£": "GBP", "ポンド": "GBP"}
KINDS = ("見積書", "納品書", "請求書", "領収書")
KIND_WORDS = ("見積", "納品", "請求", "領収", "quotation", "estimate", "packing slip", "delivery note",
              "invoice", "receipt")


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


def read_case(folder_name):
    """案件の名前を、項目と、決めきれない理由に分ける"""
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
        issues.append("複製の印のように見える")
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
            issues.append("金額かどうか決められない数字がある")
        if any(canonical(it)[:1] in tuple("@!=%&+~") for it in titles):
            issues.append("`@` `!` `=` `%` `&` `+` `~` で始まっている")
    else:
        issues.append("件名が無い")
    if len(found["yen"]) > 1:
        issues.append("円の金額が 2 つ以上ある")
    if len(found["foreign"]) > 1:
        issues.append("外貨の金額が 2 つ以上ある")
    return {
        "date": found["date"], "title": "_".join(titles), "yen": (found["yen"] or [None])[0],
        "foreign": (found["foreign"] or [None])[0], "labels": found["labels"],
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


def has_amount(folder_name):
    """予算のフォルダのように、最後に金額が付いているか"""
    words = re.split(r"[_＿\s]+", folder_name.strip())
    return len(words) > 1 and read_yen(words[-1]) is not None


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


def check_format(readme):
    """知らない形式のフォルダには書かない。ファイルが無ければ、番号を付ける前の形式 1"""
    if readme is None:
        return
    lines = readme.lstrip("\ufeff").splitlines()
    blank = next((index for index, line in enumerate(lines) if not line.strip()), len(lines))
    values = {canonical(re.split("[:：]", line, maxsplit=1)[1])
              for line in lines[:blank] if canonical(item_name(line) or "") == "形式"}
    if not values:
        looks = [line for line in lines if re.match("形式[0-9]", re.sub(r"[\W_]", "", canonical(line)))]
        if not looks:
            return
        raise Problem("フォルダの形式の番号を読み取れません。何も作らないでください")
    if len(values) > 1 or not re.fullmatch("[0-9]+", min(values)) or int(min(values)) == 0:
        raise Problem("フォルダの形式の番号を読み取れません。何も作らないでください")
    if int(min(values)) not in FORMATS:
        raise Problem(f"このスキルの知らない形式 ({min(values)}) です。何も作らず、スキルの更新を案内してください")


def place_of(request):
    """作る先の段階と、名前を重ねてはいけない案件"""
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
    if any(it["title"][:1] in ("_", "＿") for it in path):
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

    # 案件の名前は、予算の 1 つ上 (まとまり) の中で重ねない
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
                raise Problem(f"同じ名前の案件があります: {name}。同じものなら作らず、別のものなら件名を変えてください",
                              suggestedTitle=title)
        raise Problem(f"同じ名前の案件があります: {name}")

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
            problems.append(f"案件の中の「{name}」が {files.count(key(name))} 個あります")

    def lines(text):
        return [it.rstrip() for it in (text or "").strip().splitlines()]

    if wanted["memo"] and lines(request.get("memo")) != lines(wanted["memo"]):
        problems.append("メモの中身が違います")
    return {"ok": not problems, "problems": problems}


def main():
    commands = {"plan": plan, "check": check}
    if len(sys.argv) != 2 or sys.argv[1] not in commands:
        sys.exit("使い方: case.py plan | check  (JSON を標準入力に渡す)")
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
