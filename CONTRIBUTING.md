# CONTRIBUTING

規約の正本は [AGENTS.md](AGENTS.md) です。ここでは変更を出す手順だけを示します。

1. Issue を立てるか、既存の Issue を選ぶ
2. `main` から `<type>/<短い説明>` のブランチを切る
3. 変更をコミットする (署名が必要です)
4. PR を作る。タイトルは Conventional Commits 形式、本文には目的・変更点・確認方法と `Closes #N` を書く
5. `repo-core / check` が通ったら squash merge する

検証コマンドは、技術スタックが決まった時点で追記します ([#2](https://github.com/shinyaoguri/budget-bridge/issues/2))。
