# CONTRIBUTING

規約の正本は [AGENTS.md](AGENTS.md) です。ここでは変更を出す手順だけを示します。

1. Issue を立てるか、既存の Issue を選ぶ
2. `main` から `<type>/<短い説明>` のブランチを切る
3. `./scripts/check.sh` を通す (整形の検査・リリースのスクリプトのテスト・ビルド・テスト)
4. 変更をコミットする (署名が必要です)
5. PR を作る。タイトルは Conventional Commits 形式、本文には目的・変更点・確認方法と `Closes #N` を書く。見た目を変えたら、CI がコメントに並べる変更前と変更後の画面を見て、「見た目の変化」も書く
6. `repo-core / check` と `swift` が通ったら squash merge する

整形の指摘は `swift format --in-place --recursive Package.swift Sources Tests` で直せます。

## 組み立てる

macOS 26 以上と Xcode 26 以上、Gmail の取り込みのテストに Node.js が必要です。

```bash
./scripts/check.sh       # 整形の検査・ビルド・テスト
./scripts/build-app.sh   # build/BudgetBridge.app を作る
open build/BudgetBridge.app
```

ダミーのフォルダで試すときは、`open build/BudgetBridge.app --args -rootPath <フォルダ>` とすると、選んである場所を変えずに開けます。

## 構成

| パス | 内容 |
|---|---|
| [Sources/BudgetBridgeCore/](Sources/BudgetBridgeCore/) | 名前とメモの解釈、計算 |
| [Sources/BudgetBridgeFiles/](Sources/BudgetBridgeFiles/) | 実際のフォルダの読み取りと変更 |
| [Sources/BudgetBridge/](Sources/BudgetBridge/) | 画面 |
| [Sources/BudgetBridgeDocuments/](Sources/BudgetBridgeDocuments/) | PDF と写真の文字の読み取りと件名の案 |
| [Sources/MeasureDocuments/](Sources/MeasureDocuments/) | 読み取りの精度を測るコマンド |
| [gmail-import/](gmail-import/) | Gmail の添付を取り込む Apps Script (試作)。アプリとは別に動く |
| [Resources/AppIcon.icon](Resources/AppIcon.icon) | アプリのアイコン。Xcode に付属する Icon Composer で開いて直す |
| [site/](site/) | 案内のページ。`main` に入ると GitHub Pages に出る。`python3 -m http.server --directory site` で見られる |
| [scripts/shots/](scripts/shots/) | PR に載せる画面を撮り、Gyazo に上げるスクリプト |
| [docs/usage.md](docs/usage.md) | 使い方 |
| [docs/folder-format.md](docs/folder-format.md) | 置き方・名前・メモの規則の正本 |
| [docs/releasing.md](docs/releasing.md) | リリースの手順と、鍵の登録 |
| [docs/decisions/](docs/decisions/) | 設計判断の記録 (ADR) |

## 書類の読み取りの精度を測る

書類をどれだけ正しく読めるかを手元の書類で測ります ([#27](https://github.com/shinyaoguri/budget-bridge/issues/27))。

```bash
swift run -c release measure-documents <管理しているフォルダ>
```

すでにある案件の名前を正解とみなし、中の PDF と写真から読んだ金額・日付・件名と比べます。金額と日付は、いちばん確からしい候補だけでなく、アプリが入力欄に入れる値 (決めきれなければ空のまま) でも比べます。書類は Mac の外へ送らず、フォルダも変えません。出るのは件数・割合・時間だけで、書類の中身・名前・金額は出ません。Google Drive に置いているときは、まだ Mac に無い書類をダウンロードします。
