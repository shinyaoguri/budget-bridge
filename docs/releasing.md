# リリース

[release.yml](../.github/workflows/release.yml) が毎週月曜 10:23 (日本時間) に動き、前の版からの変更をまとめて [Release](https://github.com/shinyaoguri/budget-bridge/releases) を出します。`feat`・`fix`・`perf`・破壊的変更が無い週は出しません。版の決め方と理由は [ADR 0032](decisions/0032-weekly-release.md) にあります。

Release に置くもの:

| ファイル | 使い道 |
|---|---|
| `BudgetBridge.dmg` | 手で入れる人に渡す ([ADR 0223](decisions/0223-install-from-dmg.md)) |
| `BudgetBridge-X.Y.Z.zip` | アプリの更新に使う。`appcast.xml` が指しているので、消さない |
| `BudgetBridge.zip` | 上と同じもの。[案内のページ](https://shinyaoguri.github.io/budget-bridge/)と README が dmg を指すまで残す |
| `BudgetBridge-X.Y.Z.dSYM.zip` | [クラッシュの記録を調べる](#クラッシュの記録を調べる)ときに使う。利用者には要らない |
| `appcast.xml` | アプリが新しい版を知る |

dmg を開いたときの見た目は、手元でも確かめられます。Python 3.11 以上が要ります。

```bash
./scripts/build-app.sh && ./scripts/make-dmg.sh && open build/BudgetBridge.dmg
```

絵は `scripts/dmg/background.swift`、アイコンの位置とウィンドウの大きさは `scripts/dmg/settings.py` にあります。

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
| 組み立て・署名・公証 | 起動しないときは、足りない部品の名前がログに出る。公証が断られたときは、Apple の返した理由がログに出る。Apple の規約が更新され、同意を待っていることもある。dSYM の UUID が合わないか、行の情報が無いときも、ここで止まる |
| ノートと更新情報を作る | `SPARKLE_PRIVATE_KEY` と `SUPublicEDKey` が対になっていない |

## 壊れた版を出したとき

直した版を手で起動して出します。更新は版の大きい方へしか進まないので、Release を消しても、もう更新した人は前の版に戻りません。起動しない版が入ってしまったら、直した版を Release から入れ直します。

## クラッシュの記録を調べる

利用者から受け取った記録 (`.ips`) から、落ちた行を調べます。**記録には端末の識別子などが入るので、公開の Issue には載せません。**

同じ版の dSYM が要ります。同じソースから組み立て直しても代わりにならないので、リリースのたびに Release へ添えています。v0.5.0 までの版にはありません。

1. 空のフォルダに、記録を `crash.ips` という名前で置き、ターミナルでそこへ移る
2. 版を確かめる

   ```bash
   head -1 crash.ips | jq -r .app_version
   ```

3. その版の dSYM を取り、開く (`0.6.0` は 2 で出た版に変える)

   ```bash
   gh release download v0.6.0 --repo shinyaoguri/budget-bridge --pattern '*.dSYM.zip'
   ```

   ```bash
   ditto -x -k BudgetBridge-0.6.0.dSYM.zip .
   ```

4. 記録と dSYM の UUID が同じことを確かめる (大文字と小文字の違いは無視してよい)。違うと、間違った行が出る

   ```bash
   tail -n +2 crash.ips | jq -r '.usedImages[] | select(.name == "BudgetBridge") | .uuid'
   ```

   ```bash
   dwarfdump --uuid BudgetBridge.dSYM
   ```

5. 落ちた所から呼び出し元へ向かって、アプリの中の行を順に出す

   ```bash
   tail -n +2 crash.ips | jq -r '.usedImages as $images | (.lastExceptionBacktrace // []), (.threads[] | select(.triggered) | .frames) | .[] | select($images[.imageIndex].name == "BudgetBridge") | .imageOffset' | xargs printf '0x%x\n' | uniq | xargs atos -i -arch arm64 -o BudgetBridge.dSYM -offset
   ```

記録の位置は 10 進で、`atos` は `0x` の無い数も 16 進として読みます。手で 1 つずつ調べるときは、`0x` の付いた 16 進に直してください。呼び出し元の行は、呼び出しの次の行が出ることがあります。

macOS や Sparkle の中で落ちたときは、5 に出るのはアプリの側の行だけです。Sparkle の dSYM は、`swift package resolve` で取れる `.build/artifacts/sparkle/` の中にあります。

## 定期実行が止まったとき

公開リポジトリの定期実行は、60 日間動きが無いと GitHub が止めます。Actions の画面で有効に戻します。
