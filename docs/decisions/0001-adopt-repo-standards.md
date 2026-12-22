# 0001: スタックを決める前に、共通の開発規約と保護を入れる

## 状態

採用 (2026-12-22、[#1](https://github.com/shinyaoguri/budget-bridge/issues/1))

## 文脈

目的と技術スタックが未定のまま開発の準備を始めた。規約や保護を後から入れると、それまでの変更が PR も記録も無しに `main` へ入る。一方、CI やテストの雛形はスタックが決まらないと中身を書けない。

## 決定

- スタックに依存しないもの (規約・テンプレート・ADR・`main` の保護) だけを先に入れる
- 規約の共通部分は shinyaoguri/claude-plugins の「共通の核」を写し、リポ固有の規約と分ける
- `main` の保護は ruleset `repo-core` に一本化し、classic branch protection は使わない
- テストとその CI は空の雛形を置かず、[#2](https://github.com/shinyaoguri/budget-bridge/issues/2) へ持ち越す

## 影響

- 最初の変更から、Issue と PR に経緯が残る
- #2 が終わるまで、必須チェックは PR の体裁しか見ない。コードの正しさは人が確かめる
- 共通の核の検査は claude-plugins の `main` を参照するので、向こうの変更がすぐ効く
