# スマホの AI から取引を作る (試作)

Claude (Duet も)・ChatGPT (dot も)・Meta の Muse に「この請求書を、科研費Aの発注済に入れて」と頼むと、予算のフォルダに取引を作れます。Mac を開いていなくても使えます。使いたい人だけが、自分の AI に設定します。設定しなければ、アプリの動きは何も変わりません。

## 始める前に

- アプリで予算を作り、そのフォルダを **Google Drive** に置いておきます。OneDrive や iCloud Drive では使えません
- 使う AI に、予算のフォルダがある Google アカウントをつなぎます
- **フォルダの名前と渡した書類は、その AI のサービスへ送られます。** 先に「[AI に渡るもの](#ai-に渡るもの)」を読んでください

| | 設定の方法 | プラン |
|---|---|---|
| [Claude](#claude) | プラグインを追加する | Duet は Pro 以上の[有料プラン](https://support.claude.com/en/articles/17631495-get-started-with-claude-duet) |
| [ChatGPT](#chatgpt) | プラグインを追加する。パソコンのアプリが要る | dot は [Plus 以上](https://learn.chatgpt.com/docs/dots) |
| [Muse](#muse) | 最初に 1 回だけ、文を送って覚えさせる | 無料でも使える。量に上限がある |

2027 年 1 月に確かめた内容です。画面の言葉は、AI の側の更新や言語の設定で変わることがあります。

## Claude

1. パソコンのブラウザーで、Claude の[プラグインの画面](https://claude.ai/customize/plugins)を開く (「Customize」→「Plugins」)
2. 「Add」→「Add marketplace」に `shinyaoguri/budget-bridge` と入れる
3. 出てきた「BudgetBridge」を追加する。「Sync automatically」があればオンにすると、新しい版が自動で届く
4. 設定で Google Drive をつなぎ、「Capabilities」の「Code execution and file creation」をオンにする。新しい画面では「Create and edit files」という名前になっている

追加したプラグインは、同じアカウントのスマホのアプリと Duet でも使えます。次のように頼みます。

```text
この請求書を、科研費Aの発注済に入れて
```

## ChatGPT

1. パソコンの ChatGPT のアプリで「Plugins」を開き、「Add」→「Add a marketplace」に `shinyaoguri/budget-bridge` と入れる。ブラウザーの ChatGPT からは追加できない
2. 出てきた「BudgetBridge」を追加する
3. 同じ「Plugins」で、Google Drive もつなぐ

追加したプラグインは、同じアカウントのスマホのアプリと dot でも使えます。次のように、スキルの名前を添えて頼みます。

```text
BudgetBridge のスキルで、この請求書を、科研費Aの発注済に入れて
```

## Muse

最初の 1 回だけ、手順の置き場所を Muse に覚えさせます。次からは短い文で頼めます。

1. Muse の「Settings」→「Connectors」で、Google Drive をつなぐ
2. 次の文をそのまま送る

```text
次の内容を「BudgetBridge」という名前の自作スキルとして保存し、ほかの会話でも使えるようにしてください。今は保存だけで、取引は作らないでください。

予算に取引を入れてと頼まれたら、毎回、次の 2 つを新しく取得して全文を読み、SKILL.md の手順どおりに進める。保存した写しは使わない。case.py は書き直さず、そのまま実行する。取得か実行ができなければ、何も作らずに知らせる。
https://raw.githubusercontent.com/shinyaoguri/budget-bridge/main/plugins/budget-bridge/skills/budget-bridge/SKILL.md
https://raw.githubusercontent.com/shinyaoguri/budget-bridge/main/plugins/budget-bridge/skills/budget-bridge/scripts/case.py
```

3. 保存できたと返ってきたら、新しい会話で、スキルの名前を添えて頼む。書類があれば添える

```text
BudgetBridge で、今日買った電球 500 円を、科研費Aの発注済に入れて
```

Muse には、自分のスキルを登録する画面がまだありません。会話で保存したものがいつまで残るかは、公式の説明では確かめられていません。**効かなくなったら、手順 2 の文をもう一度送って、保存し直してください。**

## 頼んだ後の動き

場所・名前・残額の変わり方・メモを見せて、作ってよいかを聞いてきます。日付と金額を書類と見比べてから答えてください。「はい」と答えると、取引のフォルダと `メモ.txt` を作り、渡した書類を入れます。

同じ名前の取引がもうあれば、作らずに知らせます。

## 新しい版にする

スキルは、アプリとは別に新しくなります。アプリを更新しても、スキルは変わりません。更新した後は、新しい会話で頼みます。

| | 自動で新しくなるか | 自分で新しくする方法 |
|---|---|---|
| Claude | 「Sync automatically」をオンにしていれば、なる | 「Check for updates」を押す |
| ChatGPT | パソコンのアプリを開いたときに取り込むとみられる | パソコンのアプリを終了して、開き直す |
| Muse | 頼むたびに、いちばん新しい手順を読む | 要らない。送る文が変わったときだけ、保存し直す |

### Claude を更新する

パソコンのブラウザーで[プラグインの画面](https://claude.ai/customize/plugins)を開き、追加した `shinyaoguri/budget-bridge` の「Check for updates」を押します。同じ所の「Sync automatically」をオンにすると、次からは自動で届き、何も押さずに済みます ([Claude の説明](https://claude.com/docs/plugins/overview))。

**ZIP のファイルで入れた人**には、新しい版が届きません。次のように切り替えます。

1. 「Customize」→「Skills」で、ZIP で入れた BudgetBridge を開き、オフにしてから「…」→「Delete」で消す。プラグインとして入れたなら、「Plugins」で開いて「Remove」を選ぶ
2. [Claude](#claude) の手順 2 から、「Add marketplace」で追加する

### ChatGPT を更新する

1. パソコンの ChatGPT のアプリを、ウィンドウを閉じるだけでなく終了し、開き直す
2. 新しい会話で頼む。変わらなければ、「Plugins」で BudgetBridge を外し、もう一度追加する

自分で追加したプラグインがいつ新しくなるかは、公式の使い方に書かれていません。起動したときに取り込むことは、[開発元のリポジトリへの報告](https://github.com/openai/codex/issues/38401)を元にしています。スマホのアプリへ届くまでの時間も、確かめられていません。Codex のコマンドを使っているなら、`codex plugin marketplace upgrade` でも[取り込めます](https://developers.openai.com/plugins/build/plugins)。

### Muse を更新する

覚えさせるのは手順の置き場所だけなので、手順が新しくなっても、することはありません。

このページの「最初の 1 回だけ送る文」が変わったときは、保存し直します。[手順 2 の文](#muse)の前に、次の 1 行を足して送ります。

```text
前に保存した「BudgetBridge」は、次のものに置き換えてください。
```

### 今の版を確かめる

いちばん新しい版の番号は、[`plugin.json`](../plugins/budget-bridge/.claude-plugin/plugin.json) の `version` にあります。入っている版が画面のどこに出るかは、AI ごとに違い、確かめられていません。AI に版を聞いても、正しく答えるとは限りません。分からなければ、上の方法で更新してください。

## できないこと

- 残額や進み具合は答えません。アプリで見てください
- すでにある取引の移動・改名・削除と、予算の変更はしません。アプリか Finder で行います

## AI に渡るもの

BudgetBridge の開発者には、何も届きません。アプリが外へ送るものも変わりません。あなたが頼んだ AI が、つないだ Google Drive を読み、次のものがその AI のサービスに渡ります。

- 渡した書類と、話した内容
- 頼んだ予算の、段階と取引のフォルダの名前。件名と金額が入っています
- **同じまとまり (年度など) にある、ほかの予算のフォルダの名前。** 予算名・段階・取引の件名と金額が入っています。名前が重ならないかを調べるためです

ほかの取引に入っている書類は、読まない手順にしています。ただし、Google Drive をつなぐと、AI はそのほかのファイルも読めるようになります。渡った内容の扱いは、それぞれの AI のサービスの決まりに従います。

## うまくいかないとき

- **「プログラムを動かせない」「取得できない」と言って止まる**: 何も作られていません。Claude なら手順 4 の設定を確かめます
- **スキルを使わずに答える**: 「BudgetBridge のスキルで」と添えて、新しい会話で頼みます。Muse で直らなければ、[手順 2 の文](#muse)を送って保存し直します
- **作ったはずの取引がアプリに出ない**: Google Drive の同期を 1 分ほど待ちます。出なければ、AI につないだ Google アカウントを確かめます
- **`_作成中` で始まるフォルダが残っている**: 途中で止まったものです。残額には入りません。もう一度頼むと続きから行い、要らなければ消して構いません
- **急に使えなくなった**: AI や Google Drive の側が変わったのかもしれません。アプリはそのまま使えます。[知らせて](https://github.com/shinyaoguri/budget-bridge/issues)もらえると助かります

しくみと、この形にした理由は [ADR 0265](decisions/0265-skill-for-phone.md) にあります。
