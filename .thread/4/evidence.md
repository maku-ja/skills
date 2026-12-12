# Issue #4 根拠

テストは `tests/issue-queue/merge.test.sh`。`gh` をスタブ（`tests/issue-queue/gh`）に差し替え、ローカルの bare リポジトリを origin にした clone で merge.sh を実行する。スタブは REST のパスごとのファイルだけを返し、`gh repo view` などのポーセリンと GraphQL は失敗させるので、全ケースが REST で動く。

## AC と根拠

| AC | 満たすコード | テストのケース・観測 |
|---|---|---|
| AC1 | merge.sh の切り替え、rest.sh の各関数、`merge_pr` | `merges`（PUT の引数と、REST 以外の呼び出しが最初の 2 回だけであること）、`dry-run` |
| AC2 | rest.sh の `viewerDefaultMergeMethod` の組み立て | `two-merge-methods` |
| AC3 | `pr_checks` | `check-failed`, `check-cancelled`, `check-running`, `other-check-skipped`, `status-error`, `status-pending`, `required-check-neutral`, `required-check-is-a-status`, `statuses-unreadable` |
| AC4 | `pr_view` | `already-merged`, `fork`, `mergeable-unknown`, `conflicting` |
| AC5 | `pr_view` の `reviewDecision` | `changes-requested-by-one`, `approved-then-changes`, `changes-withdrawn`, `changes-on-second-page`, `reviews-unreadable` |
| AC6 | `unresolved_threads` | `threads-resolved`, `thread-unresolved`, `thread-resolution-unknown`, `threads-not-a-list`, `threads-unreadable` |
| AC7 | `pr_view` の `closingIssuesReferences`、`issue_labels` | `closes-no-issue`, `needs-human (...)` 3 件（`#N`・`owner/repo#N`・URL）, `closes-a-pull-request`, `issue-unreadable` |
| AC8 | `merge_pr`, `pr_state`, `merge_commit`, `push_runs` | `merge-fails-but-merged`, `merge-fails`, `merge-result-unknown`, `post-merge-run-fails` |
| AC9, AC10 | merge.sh の関数は変更前と同じ gh の呼び出し | 下の「変更前のテスト一式」 |
| AC11 | `skills/issue-queue/SKILL.md` の「マージ」の最後の項目 | 文書を読んで照合 |
| AC12 | `.github/workflows/check.yml` | PR #7 の `sync` ジョブ（`gh pr checks 7`） |

## 実行した結果

- `tests/issue-queue/merge.test.sh`: 36 passed, 0 failed（macOS、bash 5.3.9 と `/bin/bash` 3.2.57、jq 1.7.1）
- `scripts/sync.sh --check`: 通過
- `bash -n` を merge.sh と rest.sh に: 通過
- 変更前のテスト一式（コミット 1145899 のテストとスタブ）を、`MERGE_SH` にこの版の merge.sh、`BASELINE` に origin/main の merge.sh を指定して 1 回実行: 206 passed, 18 failed。GraphQL モードのケースはすべて通り、出力・終了コード・gh の呼び出しが変更前と一致した。失敗した 18 件はすべて REST モードで、意図して変えた挙動にあたる
  - 断る理由の文言が変わった: `method-ambiguous`, `method-none`, `threads-unknown-field`, `issue-unreadable`, `checks-of-current-head`
  - PR の番号・存在しない番号・削除された Issue を飛ばさずに断る: `body-pr-ref`, `body-pr-and-issue`, `body-noisy-pr-read`, `body-missing-issue`, `body-only-missing-issue`, `body-deleted-issue`, `no-tmpdir`
  - チェックを渡された SHA で読むので PR を読まない: `checks-head-unreadable`
  - 解析できない origin は、gh を呼ばずに断るのではなく、空の名前の読みが失敗して断る: `origin-unparsable`, `origin-unparsable-token`
  - この実行で `owner/repo#N` と URL の参照を拾わない版が `ship:needs-human` の Issue を見落とすと分かり（`body-keywords`, `body-url`, `body-renamed-repo`）、拾うように戻した。戻した後は `body`・`origin` を名前に含むケースだけを再実行し、上の一覧にある件だけが失敗した
- rest.sh の読み取りの関数を GitHub の実際の API に対して実行し、merge.sh の gh 版の関数と結果を比べた。PR #7（open の Draft）・#8・#6（マージ済み）で、PR の状態、チェック、閉じる Issue とそのラベル、マージコミット、マージ後の実行が一致した。レビューのスレッドと `merge_pr` は比べていない。このリポジトリは複数のマージ方式を許可しているので、rest.sh はここでは断る。比べるときはその確かめだけを外した
- shellcheck はこの環境に無く、実行していない

## 変異

rest.sh の写しに変異を 1 つずつ入れ、`MERGE_SH` で渡してテストを実行した。16 件すべてでテストが失敗した。

- レビュー: レビュアーごとの最新ではなく最初を使う、レビュアーごとに分けない、DISMISSED を数えない
- チェック: neutral を pass にする、cancelled を fail から外す、commit status を読まない、commit status の読みの失敗を無視する
- スレッド: 解決状態が分からないスレッドを通す、配列でない応答を通す
- Issue: PR の番号を Issue として通す、別リポジトリの参照を数える
- PR: fork の判定を無くす、`mergeable` の `null` を MERGEABLE にする
- マージ: `sha` を渡さない、許可された方式が複数でも先頭を使う、マージ失敗後の状態の読みの失敗を握りつぶす

## 観測していないもの

- クラウドセッションの実際の応答。`pulls/{n}/ccr/review_threads` の形（フィールド名、ページ送りの有無）は確かめられていない。読み方は Issue の試作がクラウドセッションで 11 本をマージしたときのものを受け継ぎ、解決済みと読めないものは断る
- 2 ページ以上ある実際の応答と、`actions/runs` の `event=push` の絞り込み（スタブはオプションと問い合わせ文字列を見ない）
