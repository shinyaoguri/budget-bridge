# 0007: アプリは SwiftPM とスクリプトで組み立て、サンドボックスを使わない

## 状態

採用 (2026-12-22、[#7](https://github.com/shinyaoguri/budget-bridge/issues/7))

## 文脈

画面のあるアプリには、実行ファイルのほかに `Info.plist` と署名が要る。普通は Xcode プロジェクトが受け持つが、すでに `Package.swift` でビルドとテストをしているので、構成の正本が 2 つになる。

利用者は 1 人で、自分の Mac で組み立てて使う。App Store で配る予定は無い。

## 決定

- Xcode プロジェクトを持たず、`scripts/build-app.sh` が `Package.swift` の実行ファイルと `Resources/Info.plist` から `build/BudgetBridge.app` を作る
- 署名は自分の Mac で動かすためだけのもの (ad hoc) にする
- サンドボックスを使わない。選んだフォルダの場所は、パスのまま Mac ごとの設定に置く
- 実際のフォルダに触れるコードは `BudgetBridgeFiles` に集める。画面から直接読まない

## 影響

- 構成の正本は `Package.swift` だけになり、差分が読める
- フォルダを変更しないことは、OS の制限ではなくコードで守る。`BudgetBridgeFiles` に書き込みを足す変更は、その前提で確認する
- 組み立て直すと署名が変わるので、書類フォルダなどへのアクセスの許可を、macOS がもう一度尋ねることがある
- 選んだフォルダを移動・改名すると、選び直しが要る
- ほかの人へ配るときは、Developer ID の署名と公証が別に要る ([0032](0032-weekly-release.md) で、リリースするアプリに加えた。手元の組み立ては ad hoc のまま)
