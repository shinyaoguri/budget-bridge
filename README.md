# budget-bridge

**[ダウンロードと案内のページ](https://shinyaoguri.github.io/budget-bridge/)**

研究費の予算と会計手続きを、フォルダの場所と名前だけで管理する macOS アプリです。専用のデータベースを持たないので、アプリが無くても Finder だけで同じ管理を続けられます ([ADR 0002](docs/decisions/0002-folders-as-the-only-record.md))。

```text
研究費/
  2026年度/
    科研費A_120万円/          ← 予算
      10_(検討中)/            ← 段階。かっこで囲むと残額に入れない
      20_発注済/
        2026-12-22_Acme PLAフィラメント 1.75mm 白 1kg_12800円/   ← 取引
      80_完了/
      90_(見送り)/
```

請求書や領収書 1 枚につきフォルダを 1 つ作り、手続きが進んだら次の段階のフォルダへ移します。残額は、予算と取引の名前に書いた金額から計算します。

## できること

- 予算ごとの残額と、手続きの進み具合をカンバンで見る
- 使ったお金を、消耗品や旅費などの種別ごとに合計する
- 請求書などの書類を落とし、読み取った金額や日付を確かめて取引を作る
- すべての予算をまとめて、手続きの途中の取引と、期限までに使い切れそうかを見る
- すべての予算から、件名・金額・購入先・請求書番号などで取引を探す
- 予算と段階を、手続きに合わせて作り、後から変える
- スマホの Claude・ChatGPT・Muse に頼んで、取引を作り、残額を確かめる (試作。[設定と頼み方](docs/ai.md))

アプリは、書類の読み取りを Mac の中で行い、予算や取引の名前と金額を外へ送りません。スマホの AI を自分でつないだときは、フォルダの名前と渡した書類が[その AI に渡ります](docs/ai.md#ai-に渡るもの)。

## 入れ方

macOS 26 以上の Apple Silicon の Mac で動きます。

1. [BudgetBridge.dmg](https://github.com/shinyaoguri/budget-bridge/releases/latest/download/BudgetBridge.dmg) をダウンロードして開く
2. 出てきたウィンドウで、アプリを「アプリケーション」へドラッグし、そこから開く
3. 予算を入れるフォルダを選ぶ。まだ無ければ、空のフォルダを選んで「予算を作る…」を押す

新しい版が出ると、アプリが知らせます。続きは[使い方](docs/usage.md)にあります。

## 文書

| 文書 | 内容 |
|---|---|
| [docs/usage.md](docs/usage.md) | 使い方 |
| [docs/ai.md](docs/ai.md) | スマホの AI から取引を作る方法 |
| [docs/folder-format.md](docs/folder-format.md) | フォルダの置き方・名前・メモの規則 |
| [CONTRIBUTING.md](CONTRIBUTING.md) | 組み立て方と、変更の出し方 |
| [docs/decisions/](docs/decisions/) | 設計判断の記録 (ADR) |

## 応援

無料で、すべての機能を使えます。開発を応援したい方は、[GitHub Sponsors](https://github.com/sponsors/shinyaoguri) から支援できます。支援は任意で、使える機能は変わりません。[感想や要望](https://github.com/shinyaoguri/budget-bridge/issues)も助けになります。

## ライセンス

[MIT](LICENSE)
