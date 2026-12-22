# リリース

[release.yml](../.github/workflows/release.yml) が毎週月曜 10:23 (日本時間) に動き、前の版からの変更をまとめて [Release](https://github.com/shinyaoguri/budget-bridge/releases) を出します。`feat`・`fix`・`perf`・破壊的変更が無い週は出しません。版の決め方と理由は [ADR 0032](decisions/0032-weekly-release.md) にあります。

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

## 失敗したとき

タグと Release は最後に作るので、途中で失敗しても何も残りません。原因を直して、もう一度起動します。

| 失敗した所 | 見る所 |
|---|---|
| 鍵が揃っているか確かめる | 足りない secrets の名前が出る |
| 署名の証明書を一時的なキーチェーンに入れる | `.p12` のパスワードの違いか、証明書の期限切れ |
| 組み立て・署名・公証 | 公証が断られたときは、Apple の返した理由がログに出る。Apple の規約が更新され、同意を待っていることもある |

公開リポジトリの定期実行は、60 日間動きが無いと GitHub が止めます。Actions の画面で有効に戻します。
