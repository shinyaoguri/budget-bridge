# budget-bridge

研究費の予算と会計手続きを、フォルダの場所と名前だけで管理する macOS アプリです。専用のデータベースを持たないので、アプリが無くても Finder だけで同じ管理を続けられます。

> 開発中です。まだ画面はありません。設計は [#2](https://github.com/shinyaoguri/budget-bridge/issues/2) と [ADR 0002](docs/decisions/0002-folders-as-the-only-record.md) にあります。

## 考え方

```text
研究費/
  2026年度/
    科研費A_120万円/          ← 予算
      10_検討中/              ← 段階。番号が意味を決める
      20_発注済/
        2026-12-22_Acme PLAフィラメント 1.75mm 白 1kg_12800円/   ← 案件
      80_完了/
      90_見送り/
```

請求書や領収書 1 枚につきフォルダを 1 つ作り、手続きが進んだら次の段階のフォルダへ移します。残額は、予算と案件の名前に書いた金額から計算します。詳しい規則は [docs/folder-format.md](docs/folder-format.md) にあります。

## 開発

macOS 26 以上と Xcode 26 以上が必要です。

```bash
./scripts/check.sh
```

| パス | 内容 |
|---|---|
| [Sources/BudgetBridgeCore/](Sources/BudgetBridgeCore/) | 名前の解釈と計算 |
| [docs/folder-format.md](docs/folder-format.md) | 置き方と名前の規則の正本 |
| [AGENTS.md](AGENTS.md) | 開発規約の正本 (`CLAUDE.md` はこれを取り込むだけ) |
| [CONTRIBUTING.md](CONTRIBUTING.md) | 変更の出し方 |
| [docs/decisions/](docs/decisions/) | 設計判断の記録 (ADR) |

## ライセンス

[MIT](LICENSE)
