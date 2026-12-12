# Issue #4 契約: merge.sh を GraphQL・gh ポーセリンが断られる環境でも動かす

## 目的

GitHub の GraphQL と `gh repo` / `gh pr` / `gh issue` / `gh run` が断られ、REST の `gh api` だけが通る環境（Claude Code のクラウドセッション）でも、`skills/issue-queue/merge.sh` が今と同じ条件でマージし、同じ終了コードを返す。GraphQL が使える環境での挙動は変えない。

## 方式

最初の `gh repo view` が失敗し、GraphQL の問い合わせ（`{viewer{login}}`）も断られたときだけ、その回の呼び出しをすべて REST の `gh api` に切り替える（REST モード）。それ以外は今の呼び出しのまま（GraphQL モード）。判断の経緯は `adr.md`。

## 要求の項目と AC

観測方法は、AC19・AC21 が `grep` の出力（コマンド出力）、AC22 が CI の実行結果（コマンド出力）、ほかは自動テスト `tests/issue-queue/merge.test.sh`（`gh` をスタブに差し替え、ローカルの bare リポジトリを origin にして merge.sh を実行する）。「両モード」の AC は GraphQL モードと REST モードの両方で同じ期待結果を確かめる。

| 要求の項目（Issue の文） | AC |
|---|---|
| 1. 断られる環境で merge.sh がマージする（完了条件 1） | AC1, AC2 |
| 2. 今と同じ条件でマージする（完了条件 1）。条件は merge.sh の確かめる順に下の 2a〜2n | AC3〜AC16 |
| 3. 同じ終了コードを返す（完了条件 1） | AC2, AC3〜AC17 の終了コード |
| 4. GraphQL が使える環境での挙動は変わらない（完了条件 2） | AC18 |
| 5. `--yolo` がどちらの環境でも働く（完了条件 3） | AC12 |
| 6. `--dry-run` がどちらの環境でも働く（完了条件 3） | AC15 |
| 7. SKILL.md に REST で動くときの違い 3 点が書かれている（完了条件 4） | AC19 |
| 8. 置き換え表の各行（11 行）を REST で行う | AC1（呼び出しログ）, 各行は下の対応 |
| 9. 許可が 1 つならそのマージ方式、複数なら断る | AC4 |
| 10. `mergeable` が `null` の間は読み直す | AC8 |
| 11. レビュースレッドは `ccr/review_threads`、読めなければ断る | AC10 |
| 12. マージする条件・確かめる順序・終了コードは変えない（対応方針） | AC3〜AC17, AC18, AC20 |
| 13. この環境で issue-queue がマージできる（現象の裏返し） | AC1, AC21 |
| 14. merge.sh のテストをリポジトリに置き、CI で回す（ユーザーの答え） | AC22 |

置き換え表の行と AC（表に無い `gh pr view --json state` は AC16 で `pulls/{n}` の `merged` に置き換える）: `gh repo view`→AC1・AC4、`viewerDefaultMergeMethod`→AC4、`gh pr checks`→AC5・AC6、`gh pr view`→AC7・AC8、`reviewDecision`→AC9、`closingIssuesReferences`→AC11、`gh issue view`→AC11、`reviewThreads`→AC10、`gh pr merge`→AC1・AC16、`mergeCommit`→AC1・AC17、`gh run list`→AC1・AC17。

条件 2a〜2n（今の merge.sh から数えたもの）と AC:

- 2a リポジトリを読めなければ断る → AC3
- 2b マージ方式が決まらなければ断る → AC4
- 2c 設定（`.claude/auto-merge.json`）が無い・正しくなければ断る。`--approved` では設定が無くても、PR に出ているチェックがすべて通れば進む → AC13
- 2d 失敗・キャンセルのチェックがあれば断る。必須チェックが pass し pending が無くなるまで待ち、時間切れで断る → AC5, AC6
- 2e PR が open・Draft でない・fork でない・base がデフォルトブランチ・head が判定した SHA → AC7
- 2f mergeable でなければ断る（判定中は読み直す） → AC8
- 2g 変更要求があれば断る → AC9
- 2h 未解決のレビュースレッドがあれば断る → AC10
- 2i PR が閉じる Issue が無ければ、または `ship:needs-human` の Issue があれば断る（`--approved` では確かめない） → AC11, AC13
- 2j base より遅れていれば断る（`--approved` では確かめない） → AC14
- 2k 差分が空・バイナリ・規模超過（`yolo` では規模を確かめない）・人間専用パスなら断る（`--approved` では確かめない） → AC12, AC13, AC14
- 2k' `--yolo` と `--approved` の併用は断る → AC12
- 2l `--dry-run` はマージせず、条件がそろえば終了コード 0、そろわなければ 1 → AC15
- 2m 判定した SHA だけをマージし、マージに失敗したら（マージ済みでなければ）断る → AC16
- 2n マージコミットの push の実行を待ち、失敗・時間切れ・読めない・マージコミットが見つからない・マージの結果が分からないなら終了コード 2、実行が無ければ 0 → AC16, AC17

AC:

- AC1 REST モード: ポーセリンと GraphQL が 403 を返すスタブで、条件がそろった PR を `PUT pulls/{n}/merge`（`merge_method` と判定した `sha`）でマージし、`MERGED: {マージコミット} (1 runs passed)` と終了コード 0。GraphQL・ポーセリンの呼び出しは最初の `gh repo view` と、それに続く GraphQL の問い合わせ（`{viewer{login}}`）1 回だけ
- AC2 REST モードで、origin の URL（https / ssh / `ssh://` / ホストの後にパスが続くプロキシの形、`.git` の有無）の末尾 2 つから owner/repo を取り、`GET repos/{owner}/{repo}` が返す `full_name` を以後の呼び出しと閉じる Issue の照合に使う（リネーム後の名前）。取れなければ断り（1）、URL を出すときは認証情報を取り除く
- AC3 両モード: リポジトリを読めなければ `NOT MERGED: cannot read repository`（1）。GraphQL モードは `gh repo view` が失敗し GraphQL が通る場合で、REST は呼ばない
- AC4 GraphQL モードは `viewerDefaultMergeMethod` のまま。REST モードは許可が 1 つならその方式でマージし、複数・0 なら断る（1）
- AC5 両モード: チェックは PR の今の head のものを読む（`gh pr checks` と同じ）。ページ送りで全件を読む。失敗（failure・timed_out・action_required、commit status の failure・error）・キャンセルのチェックがあれば `failed checks` で断る（1）。REST モードのバケットは `gh pr checks` と同じ分け方（success→pass、skipped・neutral→skipping、cancelled→cancel、未完了と stale などその他→pending、commit status の pending→pending）
- AC6 両モード: 必須チェックが pass になるまで待ち、pass になれば進む。pending が残る・必須チェックが現れない・必須チェックが skipping のまま時間切れなら断る（1）
- AC7 両モード: closed・merged・Draft・fork・base 違い・head 違いをそれぞれ断る（1）
- AC8 両モード: mergeable が判定中（GraphQL `UNKNOWN` / REST `null`）なら読み直し、確定後に MERGEABLE なら進み、CONFLICTING（REST `false`）なら `not mergeable: CONFLICTING` で断る（1）。6 回読んでも判定中なら `not mergeable: UNKNOWN`（1）
- AC9 両モード: 変更要求があれば `changes requested` で断る（1）。REST モードはページ送りで全件を読み、レビュアーごとの最新の APPROVED / CHANGES_REQUESTED / DISMISSED で決め、後から APPROVED・DISMISSED されたもの、COMMENTED だけのものでは断らない
- AC10 両モード: 未解決のスレッドがあれば断り（1）、無ければ進む。REST モードは `ccr/review_threads` の配列の各要素の `isResolved` / `is_resolved` / `resolved` を読み、読めない・配列でない・解決状態が真偽値で無いときは `cannot read review threads` で断る（1）
- AC11 両モード: 閉じる Issue が無ければ `PR closes no issue`、`ship:needs-human` があれば断る（1）、Issue を読めなければ断る（1）。REST モードは本文の close / fix / resolve の各活用形（`#N`・`owner/repo#N`・Issue の URL）を拾い、別リポジトリの参照・`Refs #N`・PR の番号・存在しない番号・削除された Issue は拾わない
- AC12 両モード: 規模超過は断り（1）、`--yolo` なら同じ PR をマージする（0）
- AC12' 両モード: 設定の `level` が `yolo` なら規模超過でもマージする（0）。`--yolo` でも人間専用パスは断る（1）。`--yolo --approved` は断る（1）
- AC13 両モード: `--approved` は設定なし・閉じる Issue なし・規模超過・人間専用パス・遅れ・バイナリ・空の差分でもマージする（0）。設定なしの `--approved` は PR に出ているチェックがすべて通るまで待ち、失敗・時間切れは断る（1）。`--approved` 以外は設定なし・正しくない設定で断る（1）
- AC14 両モード: base より遅れ・人間専用パス・バイナリ・空の差分は断る（1）
- AC15 両モード: `--dry-run` はマージを呼ばずに `OK (dry-run): would merge #{n} with --{方式}` と 0。`--yolo --dry-run` も同じ。`--approved --dry-run` は `OK (dry-run, approved): ...`。条件がそろわなければ 1
- AC16 両モード: マージが失敗しマージ済みでなければ断る（1）、失敗を返したがマージ済みなら続ける、状態を読めなければ `merge result unknown`（2）
- AC17 両モード: マージ後の push の実行が失敗・時間切れ・読めない・マージコミットが見つからないなら 2、実行中なら終わるまで待つ、実行が無ければ `MERGED: ... (no post-merge runs)` で 0
- AC18 GraphQL モードの出力・終了コード・`gh` の呼び出しが、変更前の merge.sh と全シナリオで一致する。例外は `gh repo view` が失敗した回の GraphQL の問い合わせ 1 回（出力と終了コードは一致）（テストを `BASELINE` に変更前の merge.sh を指定して実行して比べる）
- AC19 `skills/issue-queue/SKILL.md` に、REST で動くときの違い（手でつないだ Issue を拾わない、許可されたマージ方式が複数だと断る、変更要求の決め方、クラウドセッション以外で GraphQL が断られるとレビュースレッドを確かめられず断る）と、REST に切り替わる条件が書かれている（観測: コマンド出力。`grep -n '切り替わるのは\|手でつないだ\|方式が 1 つ\|変更要求は\|ccr/review_threads' skills/issue-queue/SKILL.md` が 5 行を返す）
- AC20 両モード: 複数の条件が破れているとき、merge.sh の確かめる順で最初のものを理由に断る（チェック → PR の状態 → 変更要求 → スレッド → 閉じる Issue → 遅れ → 差分）。PR の状態から後は、チェックを待った後の状態で判断する
- AC21 `skills/merge-gate/SKILL.md` が、GraphQL と `gh pr` が断られる環境での head と base の取り方を示す（観測: コマンド出力。`grep -n 'head.sha' skills/merge-gate/SKILL.md` が環境の事実の行を返す）
- AC22 `.github/workflows/check.yml` が `tests/issue-queue/merge.test.sh` を実行し、PR の CI でそのステップが通る（観測: コマンド出力。`gh pr checks` と、そのジョブのログの件数行）

## 画面の文言

UI なし。

## スコープ

- 対象: `skills/issue-queue/merge.sh`、`skills/issue-queue/SKILL.md`、`skills/merge-gate/SKILL.md` の head と base の取り方 1 行、テスト `tests/issue-queue/`（`merge.test.sh` と `gh` のスタブ）、それを回す `.github/workflows/check.yml` の 1 ステップ、README の開発の節に 1 行
- 対象外: クラウドセッションの `ccr/review_threads` の実際の応答（この環境からは 404 で観測できない。試作がその環境で 11 本をマージした読み方を受け継ぐ）、試作の `--human-approved`（今の merge.sh には `--approved` が既にあり、閉じる Issue を確かめないので `Refs #N` の受け入れも要らない）、`pr-revise` の GraphQL 参照

## ユーザーの答え

- 「スキルなのでテストはいらないかも」の後、merge.sh はスクリプトなのでテストがあったほうがよいかを聞かれ、置くことを勧めた。答えは「OK」: merge.sh のテストを `tests/issue-queue/` に置き、CI で回す。文章だけのスキルにはテストを足さない
