# CONTRIBUTING

規約の正本は [AGENTS.md](AGENTS.md) です。ここでは変更を出す手順だけを示します。

1. Issue を立てるか、既存の Issue を選ぶ
2. `main` から `<type>/<短い説明>` のブランチを切る
3. `./scripts/check.sh` を通す (整形の検査・リリースのスクリプトのテスト・ビルド・テスト)
4. 変更をコミットする (署名が必要です)
5. PR を作る。タイトルは Conventional Commits 形式、本文には目的・変更点・確認方法と `Closes #N` を書く
6. `repo-core / check` と `swift` が通ったら squash merge する

整形の指摘は `swift format --in-place --recursive Package.swift Sources Tests` で直せます。
