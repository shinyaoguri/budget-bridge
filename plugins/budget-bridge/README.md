# BudgetBridge のスキル (試作)

Google Drive に置いた [BudgetBridge](https://github.com/shinyaoguri/budget-bridge) の予算に、Claude・ChatGPT・Muse のチャットから取引を作ります。スマホで「この領収書を科研費Aに入れて」のように頼むと、AI が値を読み取り、作る内容を見せて確かめてから、取引のフォルダと `メモ.txt` を作ります。

設定の方法と頼み方は、[スマホの AI から取引を作る](https://github.com/shinyaoguri/budget-bridge/blob/main/docs/ai.md)にあります。

## できること

- 取引のフォルダと `メモ.txt` を、アプリの規則どおりの名前で新しく作る
- 請求書番号・購入先などを `メモ.txt` に書く

すでにある取引の移動・改名・削除と、予算の変更はしません。Mac のアプリか Finder で行います。

## 要るもの

- 予算のフォルダを Google Drive に置いていること
- 使う AI に Google Drive をつないでいること。Claude では「コード実行とファイル作成」もオンにします

## 外へ送るもの

開発者には何も送りません。フォルダの名前 (予算の名前と金額、取引の件名と金額) と、渡した書類は、使っている AI のサービスに送られます。同じまとまり (年度など) にある、ほかの予算のフォルダの名前も含みます。
