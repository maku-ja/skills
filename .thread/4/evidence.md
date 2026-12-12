# Issue #4 根拠

AC19・AC21 は `grep` の出力、AC22 は CI の実行結果で確かめ、ほかの AC はテスト `tests/issue-queue/merge.test.sh`（`gh` のスタブ `tests/issue-queue/gh`）で確かめた。テストは、`gh` のスタブとローカルの bare リポジトリを origin にした clone で merge.sh を実行し、ケースごとに終了コード・出力・`gh` の呼び出し・stderr を期待と比べる。下の表のケース名はテストの `t` の第 1 引数。モードはスタブの `gql`（ポーセリンと GraphQL に答える）と `rest`（それらを 403 で断り、`gh api` の REST だけに答える）。

## AC と根拠

| AC | 満たすコード・文書 | テストのケース・コマンド出力 |
|---|---|---|
| AC1 | REST モードへの切り替え、各読み手の REST 分岐、`merge_pr` | `merge` [rest], `rest-reads-only-rest` |
| AC2 | 切り替え部の `sed` と owner/repo の検査、`full_name` からの `name` と `R` | `origin-https`, `origin-https-no-suffix`, `origin-ssh`, `origin-ssh-url`, `origin-proxy`, `origin-unparsable`, `origin-unparsable-token`, `body-renamed-repo` |
| AC3 | 切り替え部（GraphQL の問い合わせ、`gh api "$R"`） | `repo-unreadable` [gql/rest] |
| AC4 | 切り替え部の `viewerDefaultMergeMethod` の組み立てと `case` | `method-squash` [gql/rest], `method-rebase`, `method-gql-ignores-allowed`, `method-ambiguous`, `method-none` |
| AC5 | `pr_checks` | `check-failed`, `check-timed-out`, `check-action-required`, `check-cancelled`, `status-failure`, `status-error`, `other-neutral-passes`, `checks-of-current-head`, `checks-paginated`, `statuses-paginated`, `checks-head-unreadable` |
| AC6 | `pr_checks` と手順 1 | `check-pending-waits`, `status-pending-waits`, `status-required-passes`, `check-queued-timeout`, `check-other-pending-timeout`, `required-appears-later`, `required-missing-timeout`, `required-neutral-timeout`, `required-skipped-timeout`, `no-checks-timeout`, `check-reads-fail-partly`, `check-runs-unreadable` |
| AC7 | `pr_view` と手順 2 | `closed`, `already-merged`, `draft`, `fork`, `fork-deleted`, `other-base`, `head-changed`, `pr-unreadable`, `draft-during-wait` |
| AC8 | `pr_view` の `mergeable` と手順 2 の読み直し | `conflicting`, `mergeable-unknown-then-ok`, `mergeable-unknown-then-conflicting`, `mergeable-stays-unknown`, `mergeable-known-on-last-read`, `mergeable-known-too-late` |
| AC9 | `pr_view` の `reviewDecision` | `changes-requested` [gql/rest], `changes-then-commented`, `changes-then-approved`, `changes-then-dismissed`, `approved-then-changes`, `commented-only`, `reviews-paginated`, `reviews-unreadable`, `many-reviews` |
| AC10 | `unresolved_threads` | `unresolved-thread`, `no-threads`, `threads-unreadable`, `threads-unknown-shape`, `threads-unknown-field`, `threads-snake-case`, `threads-resolved-field` |
| AC11 | `pr_view` の `closingIssuesReferences`、`closing_issues`、`issue_labels` | `closes-no-issue`, `needs-human`, `body-keywords`, `body-url`, `body-other-repo`, `body-not-keyword`, `body-every-verb`, `body-renamed-repo`, `labels-unreadable`, `body-null`, `body-pr-ref`, `body-pr-and-issue`, `body-missing-issue`, `body-only-missing-issue`, `body-deleted-issue`, `body-noisy-issue-read`, `body-noisy-pr-read`, `issue-unreadable` |
| AC12, AC12' | 手順 3（規模、人間専用パス）、引数の検査 | `too-large`, `yolo-no-size-limit`, `level-yolo-no-size-limit`, `yolo-keeps-paths`, `yolo-and-approved` |
| AC13 | 設定の読み込み、手順 3 の `--approved` | `approved-skips-human-checks`, `approved-no-config`, `approved-keeps-checks`, `approved-keeps-pr-state`, `approved-empty-diff`, `approved-behind-base`, `approved-binary`, `approved-no-config-waits`, `approved-no-config-no-checks`, `no-config`, `invalid-config` |
| AC14 | 手順 3 | `behind-base`, `human-path`, `binary`, `empty-diff` |
| AC15 | `--dry-run` の出口 | `dry-run`, `dry-run-yolo`, `dry-run-approved`, `dry-run-refuses` |
| AC16 | `merge_pr`, `pr_state` | `merge-fails`, `merge-fails-but-merged`, `merge-result-unknown`, `merge-ok-state-unreadable` |
| AC17 | `merge_commit`, `push_runs`, 手順 5 | `no-post-merge-runs`, `post-merge-run-fails`, `post-merge-run-waits`, `post-merge-run-timeout`, `post-merge-run-appears-later`, `runs-unreadable`, `merge-commit-missing`, `merge-commit-late` |
| AC18 | GraphQL モードの呼び出しは変更前と同じ文字列。一時ファイルを使わない | `BASELINE` に変更前の merge.sh（origin/main 492cab6）を指定した全件実行、`no-tmpdir` |
| AC19 | `skills/issue-queue/SKILL.md` の「マージ」の最後の項目 | `grep` が 90〜94 行（切り替わる条件と 4 つの違い）を返した |
| AC20 | 両モードで共通の判定の順序 | `order-checks-first`, `order-check-timeout-first`, `changes-during-wait`, `thread-during-wait`, `needs-human-during-wait`, `order-state-before-reviews`, `order-reviews-before-threads`, `order-threads-before-issues`, `order-issues-before-diff`, `order-behind-before-size` |
| AC21 | `skills/merge-gate/SKILL.md` の「環境の事実」1 項目目 | `grep` が 57 行を返した |
| AC22 | `.github/workflows/check.yml` のテストのステップ | PR の CI の結果（下の「自動検証」） |

各ケースを実行するモードは、テストの `t` の第 2 引数にある（`$both` は gql と rest の両方で同じ期待結果を確かめる）。REST モードにだけある読み方（本文のキーワード、レビューの集計、`ccr/review_threads`、ページ送りの一部など）のケースは rest だけで実行する。

## 変異

変異を入れた merge.sh を `MERGE_SH` でテストに渡し、関係するケースが失敗することを確かめた。44 件すべて失敗。

- `gh pr checks` のバケット（neutral を pass に、action_required を fail から外す）
- commit status が読めないときに check run だけで判定する（読みの片方の失敗を握りつぶす）
- `mergeable` の `null` を MERGEABLE にする
- fork の判定を反転する
- レビュアーごとの最新ではなく最初のレビューで判定する、DISMISSED を数えない
- 本文の参照から別リポジトリを除かない、PR の番号を除かない
- スレッドの解決状態の判定を反転する、解決状態が分からないものを通す
- 許可されたマージ方式が複数でも先頭を使う
- `gh repo view` の失敗後の GraphQL の確かめを消す
- マージ失敗後の状態読みで `merged` を見ない、マージコミットの読みで `merged` を見ない
- REST のマージで `sha` を渡さない
- origin の解析を試作の形（`https://` と `git@` だけ）に戻す
- マージ後の実行の読みで `event=push` を外す
- チェックを PR の今の head ではなく判定した SHA で読む
- check run・commit status・レビューの読みから `--paginate` を外す（3 件）
- レビューの読みの失敗を無視する
- 存在しない Issue の番号（404）・削除された Issue（410）を飛ばさずに断る（2 件）
- Issue の読みの答えを、エラー出力が混ざった出力全体と比べる
- Issue の読みの答えを、行全体ではなく行の一部で見る（`grep -x` を外す）
- Issue の読みが失敗した理由（gh のエラー）を捨てて断る
- PR の head を読めないとき判定した SHA のチェックを読む
- PR の状態をチェックの待ちの前に読む
- チェックを待つ間に PR が Draft なら断る
- `mergeable` が判定中のとき 5 回・7 回まで読む（2 件）
- マージが成功しても状態を読み、読めなければ 2 で終わる
- マージコミットを 1 回しか読まない
- push の実行が現れるのを待たない
- close / fix / resolve の活用形を一部しか拾わない
- まだ現れていない必須チェックを、pending のチェックが無ければ待たずに断る
- check run の読みの失敗を握りつぶす
- ラベルの読みの失敗を無視する
- owner/repo に API の `full_name` ではなく origin の名前を使う
- 閉じる Issue の照合には `full_name` を使い、以後の呼び出しは origin の名前のまま送る
- 解析できない origin の URL を認証情報ごと出す
- レビューを jq の引数で渡す（`many-reviews` は約 1.5 MB のレビューを渡すので、Linux の 1 引数 128 KiB の上限でも macOS の引数全体 1 MiB の上限でも赤。両方で確かめた）

## 変更が届く箇所

- `skills/issue-queue/SKILL.md`: `merge.sh` の出力（`NOT MERGED: {理由}`）で、遅れ・競合・チェックの失敗とそれ以外を分ける。GraphQL モードの理由の文字列は変わらない（AC18）。REST モードだけの理由（`unknown merge method (REST needs exactly one allowed method)`・`cannot read the issues the PR closes`・`cannot read repository: ...`）は「それ以外の理由」にあたり、人間に残る。確かめ方: 文字列を読んで照合
- merge.sh の手順 3（`issues=$(closing_issues) || refuse ...`）: `closing_issues` の失敗を `cannot read the issues the PR closes` にする。失敗するのは REST モードで Issue の読みが 404・410 以外で失敗したときだけ。確かめ方: `issue-unreadable` [rest]
- merge.sh の stderr: REST モードで Issue の読みが 404・410 以外で失敗すると、gh の出力（エラーの応答本文と gh のメッセージ）を stderr に出してから断る。issue-queue の親は merge.sh の出力から断られた理由を読む。確かめ方: `issue-unreadable` [rest] が stderr に gh の `HTTP 502` があることを確かめる
- `skills/issue-queue/SKILL.md` の承認の前の `--approved --dry-run`: `dry-run-approved` で両モードを確かめた
- CI（`.github/workflows/check.yml`）: テストのステップを足した。ubuntu の runner で通る（下の「自動検証」）
- `skills/merge-gate/SKILL.md`: merge.sh を呼ばない。`level` の意味の記述は merge.sh の挙動と変わらない（`level-yolo-no-size-limit`）

## 自動検証

- `scripts/sync.sh --check`: 通過
- PR #7 の CI（`check.yml` の `sync` ジョブ）: head 2073088 の run 48963798547 で成功。`tests/issue-queue/merge.test.sh` のステップのログは `204 passed, 0 failed`。それより後の head の結果は `gh pr checks 7`
- `bash -n skills/issue-queue/merge.sh`: 通過
- `tests/issue-queue/merge.test.sh`: 224 件通過（macOS と、Linux（`python:3.12-slim` に git・jq）のコンテナの両方）
- `BASELINE=<origin/main の merge.sh> tests/issue-queue/merge.test.sh`: 全件通過（GraphQL モードで出力・終了コード・gh の呼び出しが一致。例外は `gh repo view` 失敗後の GraphQL の問い合わせ 1 回）
- shellcheck はこの環境に無く、実行していない

## 観測していないもの

- クラウドセッションの実際の応答。この環境では `pulls/{n}/ccr/review_threads` が 404 を返す。読み方は、Issue の試作がクラウドセッションで 11 本をマージしたときのものを受け継ぎ、解決状態のフィールド名が分からないときは断る
