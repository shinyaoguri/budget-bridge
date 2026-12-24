# budget-bridge

研究費の予算と会計手続きを、フォルダの場所と名前だけで管理する macOS アプリです。専用のデータベースを持たないので、アプリが無くても Finder だけで同じ管理を続けられます。

> 開発中です。今できるのは、残額とカンバンと全体のサマリーを見ること、予算と段階のフォルダを作ること、予算・段階・まとまりの名前と金額を後から変えること、段階を後から足す・並べ替える・消すこと、書類を落とし、読み取った金額・日付・件名を確かめて案件を作ること、すでにある案件に書類を足すこと、別の段階や予算へ (まとめてでも) 動かすこと、日付・件名・金額・ラベルを直すこと、ラベルで絞り込むこと、メモを読み書きすること、関係の無いフォルダを対象から外すこと、残額から引く段階を予算ごとに選ぶことです。設計は [#2](https://github.com/shinyaoguri/budget-bridge/issues/2) と [ADR 0002](docs/decisions/0002-folders-as-the-only-record.md) にあります。

## 考え方

```text
研究費/
  2026年度/
    科研費A_120万円/          ← 予算
      10_検討中/              ← 段階。番号は並び順
      20_発注済/
        2026-12-22_Acme PLAフィラメント 1.75mm 白 1kg_12800円/   ← 案件
      80_完了/
      90_見送り/
```

請求書や領収書 1 枚につきフォルダを 1 つ作り、手続きが進んだら次の段階のフォルダへ移します。残額は、予算と案件の名前に書いた金額から計算します。検討中や見送りのように残額に入れない段階は、予算ごとに選べます。カンバンの列には段階ごとの小計が、左の一覧には年度などのまとまりごとの合計が出ます。「すべての予算」を選ぶと、予算の規模と、使った額の月ごとの推移を見られます ([ADR 0082](docs/decisions/0082-summary-of-all-budgets.md))。詳しい規則は [docs/folder-format.md](docs/folder-format.md) にあります。

## 入れ方

[Release](https://github.com/shinyaoguri/budget-bridge/releases) から `BudgetBridge-*.zip` をダウンロードして開き、`BudgetBridge.app` を「アプリケーション」へ移します。macOS 26 以上の Apple Silicon の Mac で動きます。新しい版は週 1 回、変更があったときに出ます。

新しい版が出ると、アプリが裏でダウンロードして知らせます。「更新して再起動」を押すか、次にアプリを終了したときに入れ替わります。すぐに確かめたいときは、メニューの「アップデートを確認…」を選びます。確認のために GitHub へ接続しますが、予算や案件の情報は送りません ([ADR 0034](docs/decisions/0034-in-app-update.md))。

## 開発

macOS 26 以上と Xcode 26 以上が必要です。

```bash
./scripts/check.sh       # 整形の検査・ビルド・テスト
./scripts/build-app.sh   # build/BudgetBridge.app を作る
open build/BudgetBridge.app
```

最初に開いたとき、予算と段階のフォルダが入っている、いちばん上のフォルダを選びます。まだ無ければ、空のフォルダを選んで「予算を作る…」を押すと、段階のフォルダごとできます。アプリがフォルダを変えるのは、予算や案件を作ったとき・動かしたときと、案件に書類を足したとき、予算や案件の内容、メモを保存したとき、対象外の一覧を変えたときだけです。同じ名前のものがあれば上書きせずに知らせ、作成・移動・改名と、書類の追加、対象外の変更は ⌘Z で戻せます。メモは、開いている間にほかで書き換えられていたら上書きせず、両方を見せます ([ADR 0012](docs/decisions/0012-changing-folders-safely.md))。

請求書などの書類を段階の列か予算に落とすと、中身を見ながら新しい案件を作れます。ファイルメニューの「書類から案件を作る…」でも選べます。2 枚以上を落としたときは、1 つの案件にまとめるか、1 枚ずつ別の案件にするかを選べます。1 枚ずつなら、続けて順に登録できます。案件に入るのは写しで、元の書類はそのまま残ります ([ADR 0036](docs/decisions/0036-import-by-copy-after-review.md))。

すでにある案件に足すときは、詳細の「中の書類」にある「書類を追加…」を押して選ぶか、書類をその案件のカードか「中の書類」に落とします。写しがすぐに入り、案件の名前は変わりません。同じ中身の書類がすでにあれば足さずに知らせ、名前だけが同じなら番号を付けます。

金額・日付・件名・種類は、書類から読み取って入力欄に入れます。書類にあるほかの金額と日付も並ぶので、違っていれば選び直せます。日付は、どれか 1 つに決めきれなければ空のままにします。「作る」を押すまで、フォルダは変わりません。すでにある案件では、空の欄にだけ入れ、入っている値と違えば「書類では」として並べます。名前が変わるのは「保存」を押したときです。Finder で入れた書類は、詳細の「書類から読み取る」を押すと同じように読み取ります。読み取りはすべて Mac の中で行い、書類を外へ送りません ([ADR 0041](docs/decisions/0041-proposals-from-documents.md))。

予算の名前・金額と段階は、左の一覧の予算を右クリックして「予算を編集…」を選ぶと変えられます。段階は、足す・並べ替える・空なら消すこともでき、番号はアプリが付け直します ([ADR 0074](docs/decisions/0074-editing-stages.md))。「2026年度」のようなまとまりの名前は、その見出しを右クリックします。残額から引かない段階の設定と、対象外の一覧も一緒に変わり、⌘Z 1 回で元に戻ります ([ADR 0073](docs/decisions/0073-editing-budgets-in-steps.md))。

案件は ⌘クリックで 1 件ずつ、⇧クリックで同じ列の範囲を選べます。選んだものは、ドラッグ・右クリック・画面の下の帯から、まとめて動かせます。

「ラベルで絞り込む」でラベルを選ぶと、それが付いた案件だけがカンバンに出ます。2 つ以上選ぶと、すべて付いている案件だけになります。列の件数と小計は出ている案件の分になりますが、左の一覧の残額は変わりません。

### PDF の読み取りの精度を測る

書類をどれだけ正しく読めるかを手元の書類で測ります ([#27](https://github.com/shinyaoguri/budget-bridge/issues/27))。

```bash
swift run -c release measure-documents <管理しているフォルダ>
```

すでにある案件の名前を正解とみなし、中の PDF から読んだ金額・日付・件名と比べます。書類は Mac の外へ送らず、フォルダも変えません。出るのは件数・割合・時間だけで、書類の中身・名前・金額は出ません。Google Drive に置いているときは、まだ Mac に無い書類をダウンロードします。

| パス | 内容 |
|---|---|
| [Sources/BudgetBridgeCore/](Sources/BudgetBridgeCore/) | 名前とメモの解釈、計算 |
| [Sources/BudgetBridgeFiles/](Sources/BudgetBridgeFiles/) | 実際のフォルダの読み取りと変更 |
| [Sources/BudgetBridge/](Sources/BudgetBridge/) | 画面 |
| [Sources/BudgetBridgeDocuments/](Sources/BudgetBridgeDocuments/) | PDF の文字の読み取りと件名の案 |
| [Sources/MeasureDocuments/](Sources/MeasureDocuments/) | 読み取りの精度を測るコマンド |
| [Resources/AppIcon.icon](Resources/AppIcon.icon) | アプリのアイコン。Xcode に付属する Icon Composer で開いて直す |
| [docs/folder-format.md](docs/folder-format.md) | 置き方・名前・メモの規則の正本 |
| [docs/releasing.md](docs/releasing.md) | リリースの手順と、鍵の登録 |
| [AGENTS.md](AGENTS.md) | 開発規約の正本 (`CLAUDE.md` はこれを取り込むだけ) |
| [CONTRIBUTING.md](CONTRIBUTING.md) | 変更の出し方 |
| [docs/decisions/](docs/decisions/) | 設計判断の記録 (ADR) |

## ライセンス

[MIT](LICENSE)
