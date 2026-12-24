# リリース

[release.yml](../.github/workflows/release.yml) が毎週月曜 10:23 (日本時間) に動き、前の版からの変更をまとめて [Release](https://github.com/shinyaoguri/budget-bridge/releases) を出します。`feat`・`fix`・`perf`・破壊的変更が無い週は出しません。版の決め方と理由は [ADR 0032](decisions/0032-weekly-release.md) にあります。

Release には、同じ zip を `BudgetBridge-X.Y.Z.zip` と `BudgetBridge.zip` の 2 つの名前で置きます。アプリの更新は前者を、[案内のページ](https://shinyaoguri.github.io/budget-bridge/)と README は後者を使います ([ADR 0135](decisions/0135-landing-page.md))。

次の週を待てないときは、手で起動します。

```bash
gh workflow run release.yml --ref main
```

次の版とノートは、手元でも確かめられます。

```bash
git fetch --tags
./scripts/release.sh next-version
./scripts/release.sh notes v0.2.0
```

## 鍵の登録

署名と公証の鍵は、`main` からだけ使える environment `release` に置きます。登録には Apple Developer Program のアカウントが要ります。

### 署名の証明書

1. 「キーチェーンアクセス」の「自分の証明書」で `Developer ID Application` を選び、パスワードを付けて `.p12` に書き出す
2. 証明書を登録する

   ```bash
   base64 -i certificate.p12 | gh secret set DEVELOPER_ID_P12 --env release
   ```

3. 書き出すときに付けたパスワードを登録する (入力を求められる)

   ```bash
   gh secret set DEVELOPER_ID_P12_PASSWORD --env release
   ```

4. 書き出した `.p12` を消す

### 公証の API キー

1. [App Store Connect](https://appstoreconnect.apple.com/access/integrations/api) の「チームキー」で、役割が Developer のキーを作る。`.p8` は 1 度しかダウンロードできない
2. キーを登録する

   ```bash
   gh secret set NOTARY_KEY --env release < AuthKey.p8
   ```

3. 同じ画面にあるキー ID と Issuer ID を登録する (入力を求められる)

   ```bash
   gh secret set NOTARY_KEY_ID --env release
   ```

   ```bash
   gh secret set NOTARY_ISSUER_ID --env release
   ```

### 更新用の鍵

アプリは、この鍵で署名された更新だけを受け取ります。公開鍵は `Resources/Info.plist` の `SUPublicEDKey`、秘密鍵は environment `release` に置きます。作るのは 1 度だけです。

1. 鍵を作る。秘密鍵はログインキーチェーンに入り、公開鍵が表示される

   ```bash
   swift package resolve && .build/artifacts/sparkle/Sparkle/bin/generate_keys
   ```

2. 表示された公開鍵を `Resources/Info.plist` の `SUPublicEDKey` に書く
3. 秘密鍵を書き出して登録する

   ```bash
   .build/artifacts/sparkle/Sparkle/bin/generate_keys -x sparkle-private.key
   ```

   ```bash
   gh secret set SPARKLE_PRIVATE_KEY --env release < sparkle-private.key
   ```

4. 書き出したファイルの控えをパスワード管理アプリに入れ、ファイルを消す

失くしたときは、同じ手順で作り直して公開鍵を差し替えます。Developer ID の証明書が同じなら、前の版からも更新できます。**証明書と更新用の鍵を同じ版で替えない**でください。両方が変わると、前の版は更新を受け取りません。

## 失敗したとき

タグと Release は最後に作るので、途中で失敗しても何も残りません。原因を直して、もう一度起動します。

| 失敗した所 | 見る所 |
|---|---|
| 鍵が揃っているか確かめる | 足りない secrets の名前が出る |
| 署名の証明書を一時的なキーチェーンに入れる | `.p12` のパスワードの違いか、証明書の期限切れ |
| 組み立て・署名・公証 | 起動しないときは、足りない部品の名前がログに出る。公証が断られたときは、Apple の返した理由がログに出る。Apple の規約が更新され、同意を待っていることもある |
| ノートと更新情報を作る | `SPARKLE_PRIVATE_KEY` と `SUPublicEDKey` が対になっていない |

## 壊れた版を出したとき

直した版を手で起動して出します。更新は版の大きい方へしか進まないので、Release を消しても、もう更新した人は前の版に戻りません。起動しない版が入ってしまったら、直した版を Release から入れ直します。

## 定期実行が止まったとき

公開リポジトリの定期実行は、60 日間動きが無いと GitHub が止めます。Actions の画面で有効に戻します。
