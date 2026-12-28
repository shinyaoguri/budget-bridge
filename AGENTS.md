# AGENTS.md

budget-bridge の開発規約の正本。`CLAUDE.md` はこのファイルを取り込むだけにする。

<!-- repo-core:begin sha256=db4c0334333a 生成物。直すのは shinyaoguri/claude-plugins の plugins/repo-standards/core/core.md -->
## 共通の核

shinyaoguri のリポジトリに共通する最低限の規約。**食い違うときは、この節の外に書いたリポ固有の規約が優先する。**

1. 変更は Issue から始め、PR 本文の `Closes #N` で閉じる (コミット側に書くと squash で消える)。閉じる Issue が無い例外には `no-issue` ラベルを付ける。CI が紐づけを見ていないリポでは任意
2. main へは PR と CI を通してだけ入れる。直接 push・force push・検査の迂回をしない
3. ブランチは `<type>/<短い説明>`。PR タイトルとコミットは Conventional Commits (`<type>(<scope>): <要約>`。type は feat / fix / docs / refactor / test / chore / ci / perf / build)。squash merge なので、PR タイトルがそのまま履歴になる
4. 1 PR は 1 つの説明で筋が通る範囲にする。途中で見つけた問題は、根本原因が同じなら同じ PR で直し、違えば起票する
5. 着手したら Issue に `status: in progress` を付け、merge か中断で外す
6. プラン・経過・決定は、会話や記憶ではなく Issue / PR に残す。PR 本文には目的・変更点・確認方法を書く
7. 恒久的な設計判断は ADR に書く。置き場は既にある所 (無ければ `docs/decisions/`)、新しい番号はその決定を扱う Issue の番号にする
8. バグ修正は、失敗する再現テストを先に書く
9. 新しいゲート・フック・ラベル・ワークフローは、塞ぐ実害を Issue で示せるときだけ足す
10. 秘密情報・個人情報・実データを、コミットにも投稿にも載せない
11. エージェントの投稿と、新しく作る Issue / PR の本文には、末尾にエージェント名とモデルの署名を付ける
12. PR 本文が揃い、必須チェックがあるリポでは、指示を待たず `gh pr merge --auto --squash` を掛けてよい。人の判断を待つ PR は Draft にして、理由を先頭に書く
<!-- repo-core:end -->

## 現状

- 研究費の予算と会計手続きを、フォルダの場所と名前だけで管理する macOS アプリ。専用のデータベースは持たない ([ADR 0002](docs/decisions/0002-folders-as-the-only-record.md))
- フォルダを変更する機能は、予算の作成、案件の作成 (書類を入れるものを含む)・移動、すでにある案件への書類の追加、案件を別の案件へまとめること ([ADR 0151](docs/decisions/0151-merging-cases.md))、内容の編集による改名、予算・段階・まとまりの名前と金額の変更 ([ADR 0073](docs/decisions/0073-editing-budgets-in-steps.md))、段階の追加・並べ替えと空の段階の削除 ([ADR 0074](docs/decisions/0074-editing-stages.md))、予算の削除 ([ADR 0107](docs/decisions/0107-deleting-budgets.md))、`メモ.txt` の保存、予算の期間と日付、色の変更 (予算の `メモ.txt` に書く。[ADR 0123](docs/decisions/0123-budget-dates-in-memo.md)、[ADR 0216](docs/decisions/0216-colors-of-budgets.md))、対象外の印 (名前の先頭の `_`) と、残額に入れない段階の印 (名前を囲むかっこ) の付け外し ([ADR 0093](docs/decisions/0093-keep-meaning-in-names.md))
- 残額・段階・段階の並び順に関わることは名前だけに書き、ほかの情報は `メモ.txt` に置く (請求書番号もここ)。設定から、ほかのフォルダを名前や場所で指さない ([ADR 0093](docs/decisions/0093-keep-meaning-in-names.md))
- 段階の番号は並び順だけを決める。番号の範囲に意味を持たせない ([ADR 0065](docs/decisions/0065-stage-number-is-only-order.md))。予算を作るときの番号はアプリが振り、番号の付け方は予算ごとに違ってよいので、別の予算の番号とは比べない ([ADR 0069](docs/decisions/0069-app-assigns-stage-numbers.md))
- 新しい予算の段階は、いつも `NewBudget.standardStages` の 4 つから始める。ほかに選べる段階は、いまある予算のフォルダから `StageCandidates` だけで求め、設定にもフォルダにも保存しない ([ADR 0172](docs/decisions/0172-stage-candidates.md))
- 段階の並びと次の段階は `StageOrder` だけで決める。番号の後ろの英字 (`30a_`) は枝で、段階の名前には含めない ([ADR 0070](docs/decisions/0070-branches-in-stage-names.md))
- カンバンは予算を選んだときだけ出し、「すべての予算」では `SummaryView` を出す。残額から引く案件は `Budget.deductions` だけで選び、残額とラベルごとの額で共用する ([ADR 0082](docs/decisions/0082-summary-of-all-budgets.md))
- 予算の期間とラベル付きの日付は、予算のフォルダの `メモ.txt` から `BudgetSchedule` だけで読む。書いていない側は年度で補い、読めないときは年度とみなさず理由を出す。残額には使わない。書くのは `ScheduleDraft` だけで、直した行のほかは元の文字のまま残す ([ADR 0123](docs/decisions/0123-budget-dates-in-memo.md))
- 検索は、すべての予算の案件を名前と `メモ.txt` から探す。一致の規則と並びは `CaseSearch.swift` (`BudgetBridgeCore`) だけに置く。メモは検索中だけ読み、人が押すまでダウンロードを起こさず、読めなかった数を必ず出す ([ADR 0113](docs/decisions/0113-search-across-budgets.md))
- 前面にいる間は、フォルダの変更の通知 (`FolderWatcher`) を受けるたびに読み直す。手元に取得していないフォルダの中の変更は通知されないので、30 秒ごとの読み直しも残す ([ADR 0144](docs/decisions/0144-follow-folder-changes.md))
- `LedgerStore` は管理するフォルダ 1 つだけを扱い、選び直したら `OpenedRoot` が新しいものに差し替える。状態を初期値に戻す処理を書かない。画面の外で `LedgerStore` を持ち続けず、使うたびに `OpenedRoot` から取る ([ADR 0183](docs/decisions/0183-one-store-per-root.md))
- 予算の並び順は、残額に関わらない見た目の好みとして Mac の中の設定に置く。並べるのは `Ledger.arrange(by:)` だけで、画面ごとに並べ替えない ([ADR 0167](docs/decisions/0167-order-of-budgets.md))
- 予算の色は、予算の `メモ.txt` に `色: #2C8EFE` と書く。読み書きは `BudgetColor` だけで行い、色の行のほかは変えない。グラフには `budgetTint`、予算の名前の前の印には `BudgetDot` で出し、濃さの意味と超えた額の赤は変えない ([ADR 0216](docs/decisions/0216-colors-of-budgets.md))
- 案件が「手続きの途中」か「検討中」かは、`StageOrder.progress(at:)` だけで決める。段階の並びと残額から引くかだけを見て、名前や番号では決めない ([ADR 0101](docs/decisions/0101-summary-for-next-actions.md))
- アプリのコードは 3 つに分ける。`Sources/BudgetBridgeCore/` は名前とメモの解釈と計算で、画面とファイルシステムに触れるコードを置かない。`Sources/BudgetBridgeFiles/` は実際のフォルダの読み取りと変更。`Sources/BudgetBridge/` は画面
- 書類から読めた値は、新しい案件と、すでにある案件の入力欄に入れるところまでにする。すでにある値は変えず、違う値を横に並べる ([ADR 0041](docs/decisions/0041-proposals-from-documents.md))。`Sources/BudgetBridgeDocuments/` が PDF の文字と件名の案。`BudgetBridgeCore` の `DocumentFacts` が金額・日付・種類・請求書番号 (`InvoiceNumbers`) を探す規則、`DocumentProposal` が欄に入れる値の選び方、`DocumentReadings` がすでにある案件の書類を読んだ結果。書類を順に読んで件名の案を頼む処理は、新しい案件もすでにある案件も `DocumentValueReader` を通す。実際の案件では 3 件 (書類 12 件) で測っただけなので、正解率を根拠にしない ([#27](https://github.com/shinyaoguri/budget-bridge/issues/27)。測るコマンドは `Sources/MeasureDocuments/`)
- アプリは `./scripts/build-app.sh` で `build/BudgetBridge.app` に組み立てる ([ADR 0007](docs/decisions/0007-swiftpm-app-without-sandbox.md))。ダミーのフォルダで試すときは `open build/BudgetBridge.app --args -rootPath <フォルダ>` とすると、選んである場所を変えずに開ける
- Gmail の添付の取り込み (試作) は `gmail-import/` の Apps Script で、アプリとは別に動く。段階の並ぶフォルダごとに、フォルダと同じ並びのラベル (`💰/2026年度/科研費A`) を作り、付いたメールを先頭の段階に入れる。ほかのラベルには触れず、段階の名前には意味を持たせない。予算・段階・案件の名前か `メモ.txt` の読み方を変えたら、`gmail-import/Code.js` と `gmail-import/tests/` の例も確かめる ([ADR 0146](docs/decisions/0146-import-from-gmail.md)、[ADR 0158](docs/decisions/0158-import-into-first-stage.md)、入れ方は [docs/gmail-import.md](docs/gmail-import.md))
- リリースは週 1 回 `release.yml` が行う。版はタグだけで持ち、次の版とノートは PR タイトルの型から決まる ([ADR 0032](docs/decisions/0032-weekly-release.md)、手順は [docs/releasing.md](docs/releasing.md))
- 案内のページは `site/` の HTML と CSS だけで、`main` に入ると GitHub Pages に出る。外部のものを読み込まない。動く環境・できること・外へ送るものを変えたら、同じ PR で直す。画像の予算はダミーにする ([ADR 0135](docs/decisions/0135-landing-page.md))
- 不具合の報告は、人が診断情報を確かめてから GitHub Issue のフォームを開く。中身は `ProblemReport` (`BudgetBridgeCore`) だけで作り、名前・金額・パス・メモ・エラーの文を入れない。フォルダの変更・読み取りとメモの失敗は、`LedgerStore.recentFailures` に種類と番号だけを残す ([ADR 0138](docs/decisions/0138-problem-reports.md))
- アプリは Sparkle で自分を更新する ([ADR 0034](docs/decisions/0034-in-app-update.md))。Sparkle に触れるのは `Updater` だけで、画面とテストは `AppUpdate` を使う。版が `0.0.0` のアプリ (手元の組み立て) では動かない
- 検証は `./scripts/check.sh` (整形の検査・ビルド・テスト・リリースのスクリプトのテスト・リリースした見本の検査・Gmail の取り込みのテスト。node が要る)。CI の `swift` は、これと `./scripts/build-app.sh`、`./scripts/check-launch.sh` (起動するか) を呼ぶ。整形は `swift format --in-place --recursive Package.swift Sources Tests` で直す
- 機能を足す・変える PR には、その振る舞いのテストを含める。失敗する場合か境界の値を 1 つ以上入れ、実装を一時的に壊してテストが落ちることを確かめる。画面の部品 (View) は自動ではほとんどテストしていないので、処理は `LedgerStore` か `BudgetBridgeCore` に置いてテストし、画面で確かめたことと確かめていないことを PR の「確認方法」に書く

## 非自明な注意

- 使い方の説明は [docs/usage.md](docs/usage.md) に書く。機能を足しても README には足さず、「できること」の項目が変わるときだけ直す
- 同梱するものや署名を変えたら `./scripts/check-launch.sh` を通す。誤りは組み立てを通り、起動したときに初めて現れる
- 名前の規則の正本は [docs/folder-format.md](docs/folder-format.md)。`BudgetBridgeCore` の解釈を変えたら同じ PR で直す
- フォルダを変更するコードは `FolderWriter` だけに置き、上書きと、中身のあるフォルダの削除をしない。例外は、人が警告を確かめた予算の削除だけで、中身ごとゴミ箱へ移す ([ADR 0107](docs/decisions/0107-deleting-budgets.md))。取り消しで片付けるときも、作ったときのままのものをゴミ箱へ移すだけにする ([ADR 0012](docs/decisions/0012-changing-folders-safely.md))
- いくつかのフォルダを一緒に改名するときは、`FolderWriter.perform` に手順を渡す。途中で失敗したときに戻る
- 左の一覧の予算の操作は `BudgetCommand` に足す。「…」と右クリックは、同じ `BudgetMenu` を出す
- 段階のフォルダ名は `Stage.folderNames` と `Stage.folderName` だけで作る。`Stage.name` にはかっこと枝の英字が含まれないので、名前から組み立てると印が落ちる
- 落とした案件と書類は、`dropTarget` の 1 か所で受ける。落とす先を重ねると、内側だけが受け、外側には何も届かない。カードのように重ねるときは、内側も案件と書類の両方を受け、自分で扱わないものを外側の処理へ渡す。Finder は PDF と画像をファイルの場所 (`fileURL`) では渡さないので、`loadInPlaceFileRepresentation` で元の場所を得る
- `メモ.txt` などの保存に `Data` の `.atomic` を使わない。Google Drive で別のファイルとして扱われるおそれがある ([ADR 0012](docs/decisions/0012-changing-folders-safely.md))
- 書類は、案件に写しを置き終えてから元をゴミ箱へ移す。逆にしない。リンクの先や、ほかのアプリが管理しているファイルは片付けない ([ADR 0089](docs/decisions/0089-move-documents-into-cases.md))
- 名前の読み方を変えて、前の版のアプリが残額を違って出すか、書き込んで壊すようになるときは、`LedgerFormat.current` を上げる。メモの項目を足すだけなら上げない。上げても、前の番号のフォルダはその番号の規則のまま読み書きできるようにし、黙って移行しない ([ADR 0093](docs/decisions/0093-keep-meaning-in-names.md) の「互換性」)
- テストで使う設定は `TemporaryDefaults` で作る。`UserDefaults(suiteName:)` に名前を渡すと、実行するたびに `~/Library/Preferences` にファイルが残る
- `Tests/Samples/` は前の版のフォルダと設定の見本。`CompatibilityTests` が落ちたら、見本ではなくアプリを直す。読み方を足したら、見本も新しいファイルで足す。リリースに入った見本を変えると `./scripts/check-samples.sh` が落とす ([ADR 0098](docs/decisions/0098-frozen-samples.md))
- フォルダを変える操作は `FolderChange` の `case` で表し、行うのと取り消すのに要る値だけを持たせる。足すと、逆向き・実行・画面の文・報告の名前の書き忘れはコンパイルで止まる。文の一覧は `Tests/BudgetBridgeTests/FailureMessages.txt` にあり、変えたら一緒に直す ([#182](https://github.com/shinyaoguri/budget-bridge/issues/182))
- ウィンドウに重ねて出すもの (シート・ファイルの選択画面・確認) は `SheetPresenter` から開き、同時に 1 つだけにする。重ねると、後のものは出ないまま出したことになり、開き直すまで二度と出なくなる ([#185](https://github.com/shinyaoguri/budget-bridge/issues/185))
- 印刷は `SheetPresenter.printPDFs` から行う。入らない PDF は、印刷画面を出す前に必ず伝える。PDF をつなぐのは `PrintBundle` だけで、印刷を許していない PDF はここで断る。`PDFDocument.printOperation` は使わない (プリンタの余白によって中身が端へずれる)
- シートから行う操作は `SheetSubmission` で行い、できなかった理由をシートに出す。帯はシートの後ろに隠れるので、できたときの知らせだけを渡す
- フォルダの変更もメモの保存も、`FolderChangeQueue.add` に並べて行う。知らない形式のフォルダを変えないための確認が、ここにある
- ルートに置く AI 向けの案内は `RootGuide.agents`。このリポジトリの `AGENTS.md` とは別のもの。文章を変えたら、規則を知らない AI に頼んで効くことを確かめる ([ADR 0149](docs/decisions/0149-guide-for-agents.md))
- 案件の名前は `CaseName.standardFolderName` だけで作る。別の意味に読まれる形や隠しフォルダになる形を、ここで断っている
- フォルダの読み取りと変更は、Google Drive の取得を待って長く止まることがある。画面のスレッドからも、Swift の並行処理のスレッドからも直接呼ばない
- `.github/ISSUE_TEMPLATE/bug.yml` の名前と、欄の id `diagnostics` を変えない。配ったアプリが、この 2 つを URL に入れて開く
- `measure-documents` の出力は、公開の Issue に貼る前提。件数・割合・時間だけにし、書類の中身・名前・金額・パスを足さない
- 正規表現は関数の中に書かず、`nonisolated(unsafe) private static let` に出す。中に書くと呼ぶたびに組み立てられ、案件が数百件あるだけで読み直しに 0.1 秒以上かかる。`Regex` は `Sendable` ではないが、変換の処理を付けないリテラルなら、組み立てた後は読むだけなので共有してよい ([#178](https://github.com/shinyaoguri/budget-bridge/issues/178))
- 数字の判定に `isNumber` や正規表現の `\d` を使わない。「万」や「一」にも当てはまる。`Character.isDigit` と `[0-9]` を使う
- 公開リポジトリなので、実在の予算・口座・取引のデータを、テスト用データや Issue にも載せない。例が要るときはダミー値を作る
- `main` は署名の無いコミットを受け付けない (ruleset `repo-core`)
- 上の「共通の核」の区間は写しなので手で直さない。CI が書き換えを検出して落とす
