# Issue #4 根拠

テストは `tests/issue-queue/merge.test.sh`。`gh` をスタブ（`tests/issue-queue/gh`）に差し替え、ローカルの bare リポジトリを origin にした clone で merge.sh を実行する。スタブは REST のパスごとのファイルだけを返し、`gh repo view` などのポーセリンと GraphQL は失敗させるので、全ケースが REST で動く。

## AC と根拠

| AC | 満たすコード | テストのケース・観測 |
|---|---|---|
| AC1 | merge.sh の切り替え、rest.sh の各関数、`merge_pr` | `merges`（PUT の引数と、REST 以外の呼び出しが最初の 2 回だけであること）、`dry-run` |
| AC2 | rest.sh の `viewerDefaultMergeMethod` の組み立て | `method-merge_commit`, `method-rebase_merge`, `merges`（squash）, `two-merge-methods` |
| AC3 | `pr_checks` | `check-failed`, `check-cancelled`, `check-timed_out`, `check-action_required`, `check-superseded`, `check-rerun-fails`, `together-*`（失敗・取り消し、実行中、スキップ、成功の隣り合う組）, `check-of-another-workflow`, `check-skipped-in-another-workflow`, `check-of-a-workflow-of-the-same-name`, `check-superseded-by-the-same-name`, `check-of-an-unlisted-workflow`, `check-with-an-unlisted-workflow`, `check-superseded-in-an-unlisted-workflow`, `check-of-another-event-unlisted`, `check-skipped-in-another-event-unlisted`, `check-of-another-unlisted-workflow`, `check-of-an-app-with-an-unlisted-workflow`, `check-of-another-event`, `check-and-status-of-one-name`, `check-of-agents`, `check-of-codespaces`, `check-of-copilot-swe-agent`, `check-of-dependabot`, `check-of-codeql`, `check-of-workflow_dispatch`, `check-of-pull_request_review_comment`, `check-of-create`, `check-of-release`, `check-running`, `other-check-skipped`, `status-error`, `status-pending`, `required-check-neutral`, `required-check-is-a-status`, `unreadable-status`, `unreadable-check-runs`, `unreadable-runs`, `unreadable-workflows` |
| AC4 | `pr_view` | `already-merged`, `fork`, `draft`, `other-base`, `head-moved`, `mergeable-unknown`, `conflicting` |
| AC5 | `pr_view` の `reviewDecision` | `changes-requested-by-one`, `approved-then-changes`, `changes-withdrawn`, `changes-on-second-page`, `merges`（`--paginate` を渡した呼び出しの記録）, `reviews-unreadable` |
| AC6 | `unresolved_threads` | `threads-resolved`, `thread-unresolved`, `thread-resolution-unknown`, `threads-not-a-list`, `threads-unreadable` |
| AC7 | `pr_view` の `closingIssuesReferences`、`issue_labels` | `closes-no-issue`（キーワードの無い参照、別リポジトリ、PR）, `needs-human`, `needs-human-markdown-link`, `needs-human-in-a-list-,`, `needs-human-in-a-list-`, `mention-after-a-closed-issue`, `markdown-link-after-a-closed-issue`, `mention-after-a-reference-without-link`, `reference-without-link`, `issue-unreadable`, `merges`（`Accept` を渡した呼び出しの記録） |
| AC8 | `merge_pr`, `pr_state`, `merge_commit`, `push_runs` | `merge-fails-but-merged`, `merge-fails`, `merge-result-unknown`, `post-merge-run-fails`, `post-merge-run-of-an-unlisted-workflow`, `post-merge-unreadable-runs`, `post-merge-unreadable-workflows`, `merges`（`event=push` を渡した呼び出しの記録） |
| AC9, AC10 | merge.sh の関数は変更前と同じ gh の呼び出し | 下の「通常の環境」。REST の `--dry-run` は `dry-run` |
| AC11 | `skills/issue-queue/SKILL.md` の「マージ」の最後の項目 | 文書を読んで照合 |
| AC12 | `.github/workflows/check.yml` | PR #7 の `sync` ジョブ（`gh pr checks 7`） |
| AC13 | `skills/merge-gate/SKILL.md` の「環境の事実」 | 文書を読んで照合。クラウドセッションで `gh api repos/maku-ja/skills/pulls/7 --jq .head.sha` が head を返した |

## 変更が届く箇所

- merge.sh の条件（各関数の戻り値を受ける行）: 通常の環境は下の「通常の環境」、REST は上のテスト
- `skills/issue-queue/SKILL.md`: 親は merge.sh の `NOT MERGED: {理由}` のうち、遅れ・競合・チェックの失敗とそれ以外を分ける。REST で増える理由（`the repository must allow exactly one merge method when only REST works`）は「それ以外」にあたる。文字列を読んで照合
- `skills/merge-gate/SKILL.md` は merge.sh を呼ばない
- CI と README: テストの 1 ステップと 1 行

## 実行した結果

- `tests/issue-queue/merge.test.sh`: 81 passed, 0 failed（macOS）。Linux は PR の CI
- `scripts/sync.sh --check`、`bash -n`: 通過
- shellcheck はこの環境に無く、実行していない

### 通常の環境

以前のテスト一式（コミット 1145899）を、4c797ed の merge.sh を `MERGE_SH`、origin/main の merge.sh を `BASELINE` にして実行した。GraphQL モードのケースはすべて通り、出力・終了コード・gh の呼び出しが変更前と一致した。merge.sh はその後変えていない。

### 実際の API との比較

`pr_checks` と `pr_view` の結果を、同じ PR の `gh pr checks`・`gh pr view` と比べ、次の PR で一致した。

- maku-ja/skills#6・#7・#8、maku-ja/kobayashi-shigen-scrap-manager#1300・#1877・#1881
- 同じワークフローが同じ SHA で複数回走った supabase/supabase#54957、`run-name` を使う home-assistant/core#194630、同じ名前のワークフローが 2 つある github/gh-aw#90988、組織の必須ワークフローが走った grafana/grafana#140636・grafana/grafana#138558・getsentry/sentry#135757、チェックが 767 件ある pytorch/pytorch#209910
- `gh pr checks` に出ない実行がある PR
  - `workflow_dispatch`: home-assistant/core#190036、github/gh-aw#91552、vercel/next.js#103416
  - `pull_request_review_comment`: anthropics/claude-code-action#2178・#2179・#2199・#2208、cloudflare/workers-sdk#17794、github/gh-aw#91313
  - Copilot のレビュー: cli/cli#15384、vercel/next.js#101598
  - Copilot のコーディングエージェント: cli/cli#15349、microsoft/vscode#345307、dotnet/runtime#133217・#136064
- GitHub の設定で CodeQL が走った fastapi/fastapi#16992
- 閉じる参照が `GH-N` の scipy/scipy#26875、Markdown のリンクの cacack/my-family#2160・cli/cli#15384、カンマ区切りの rust-lang/rust-clippy#18254、空白区切りの kubernetes/autoscaler#10913、Markdown のリンクが並ぶ scramb/memory-manager#301・syashin90/ai-for-developers-project-387#15、コメントの URL の ggml-org/llama.cpp#35450
- キーワードがコメントの中だけにある OpenMontageInc/OpenMontage#1092
- 閉じる参照の先を見る権限が無い Felix-Ruh/agconflo#151、duyquangnvx/workflows#15、elastic/kibana#312383、LabKey/server#1586、auroralabs-loci/openssl#764、grafana/plugin-tools#3235

違ったのは次の PR。

- cloudflare/workers-sdk#17808: 画面から手でつないだ Issue（SKILL.md の「マージ」）
- php/php-src#26234: 削除された Issue への参照（ADR-004）
- base がデフォルトブランチでない PR（ADR-004）
- epics-rs/epics-rs#115: 2026 年 9 月に作られ、カンマで続く参照を gh が数えない（ADR-004）

`push_runs` の結果は、`run-name` を使う instantOS/instantMENU の 14d999db で `gh run list` と一致した。

`create`・`release`・Dependabot・Codespaces の実行は、それらが走ったコミットの `statusCheckRollup`（`gh pr checks` が読む GraphQL のフィールド）に無いことを確かめた。

### クラウドセッション

maku-ja/skills のクラウドセッションで 5b20058 を実行した。

- `gh repo view` と GraphQL が 403 で断られ、merge.sh は rest.sh に切り替わった。このリポジトリはマージ方式を複数許可しているので、`--dry-run` は `the repository must allow exactly one merge method when only REST works` と終了コード 1
- rest.sh の読み取りの関数を #6・#7・#8 に対して個別に呼ぶと、PR の状態・チェック・閉じる Issue とラベル・マージコミット・マージ後の実行を読めた。`ccr/review_threads` は 3 本とも空の配列

## 変異

rest.sh の写しに変異を 1 つずつ入れてテストを実行し、すべてで失敗した。

- マージ方式: merge と rebase の対応を入れ替える（2 件）
- チェック: timed_out・action_required を fail から外す（2 件）、読めないときに空を返す、同じチェックの古い実行も数える、古い方の実行を使う、同時に始まった実行で応答の順の最後を使う、同時に始まった実行の悪い順を入れ替える（3 件）、ワークフロー・イベント・commit status を区別しない（3 件）、ワークフローを名前でなく id や実行の名前で区別する（2 件）、一覧に無いワークフローを id やイベントで区別しない（2 件）、一覧に無いワークフローのチェックを悪い結果にまとめない、すべてのワークフローのチェックを悪い結果にまとめる、イベントが違うチェックや GitHub App のチェックもまとめる（2 件）、悪い結果でなく新しい結果や一覧に無い側の結果にまとめる（2 件）、`gh pr checks` に出ない実行を数える（Copilot のレビュー・Copilot のコーディングエージェント・Dependabot・Codespaces とイベント 4 つの 8 件）、CodeQL の実行を数えない
- PR: Draft・head・base を読まない（3 件）、`--paginate` を外す
- レビュー: レビュアーごとの最新ではなく最初を使う
- スレッド: 解決状態が分からないスレッドを通す
- Issue: `Accept` を外す、別リポジトリの参照を数える、リポジトリ名の大文字と小文字を区別する、PR への参照を数える、カンマや空白で続く参照を数えない（2 件）、段落のすべての参照を数える、続く Markdown のリンクを数える、クラスでなくタグのどこかで `issue-link` を探す、印の直後でないリンクを数える、コロンの後のリンクを数えない
- マージ後: `event=push` を外す、ワークフローの名前に実行の `name` を使う、一覧に無いワークフローの名前を空にする、一覧を読めなくても続ける

## 観測していないもの

- クラウドセッションで、スレッドのある PR に対する `ccr/review_threads` の応答。解決状態のフィールド名は Issue の試作の読み方を受け継ぎ、解決済みと読めないものは断る
- クラウドセッションでの、条件がそろった PR の `--dry-run` とマージ
