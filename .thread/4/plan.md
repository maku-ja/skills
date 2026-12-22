# Issue #4 契約: merge.sh を GraphQL・gh ポーセリンが断られる環境でも動かす

## 目的

GitHub の GraphQL と `gh repo` / `gh pr` / `gh issue` / `gh run` が断られ、REST の `gh api` だけが通る環境（Claude Code のクラウドセッション）でも、`skills/issue-queue/merge.sh` が今と同じ条件・順序でマージし、同じ終了コードを返す。GraphQL が使える環境での挙動は変えない。

## 方式

merge.sh は GitHub の読み書きを関数（`pr_checks`・`pr_view`・`unresolved_threads`・`issue_labels`・`merge_pr`・`pr_state`・`merge_commit`・`push_runs`）に置き、中身は変更前と同じ gh の呼び出しにする。最初の `gh repo view` が失敗し、GraphQL の問い合わせ（`{viewer{login}}`）も断られたときだけ、同じフォルダの `rest.sh` を読み込む。`rest.sh` はリポジトリを REST で読み、同じ名前の関数を REST 版で定義し直す。REST 版は元の gh コマンドと同じ形を返すので、条件の判定は merge.sh の 1 か所のまま。判断の理由は `adr.md`。

## 要求の項目と AC

| 要求の項目（Issue の文） | AC |
|---|---|
| 断られる環境で merge.sh がマージする（現象、完了条件 1） | AC1 |
| 今と同じ条件・順序・終了コード（対応方針、完了条件 1）。条件の判定は両方の環境で merge.sh の同じ行 | AC1〜AC8 |
| GraphQL が使える環境での挙動は変わらない（完了条件 2） | AC9 |
| `--yolo`・`--dry-run` がどちらの環境でも働く（完了条件 3） | AC10 |
| SKILL.md に REST で動くときの違いが書かれている（完了条件 4） | AC11 |
| 置き換え表: `gh repo view`、`viewerDefaultMergeMethod` | AC1, AC2 |
| 置き換え表: `gh pr checks` | AC3 |
| 置き換え表: `gh pr view` | AC4 |
| 置き換え表: `reviewDecision` | AC5 |
| 置き換え表: `reviewThreads` | AC6 |
| 置き換え表: `closingIssuesReferences`、`gh issue view` | AC7 |
| 置き換え表: `gh pr merge`、`mergeCommit`、`gh run list` | AC1, AC8 |
| この環境で issue-queue がマージまで進める（現象の裏返し）。merge-gate の head と base の読みを含む | AC1, AC13 |

## AC

| AC | 内容 | 確かめ方 |
|---|---|---|
| AC1 | REST だけが通る環境で、条件がそろった PR を `PUT pulls/{n}/merge`（`merge_method` と渡された `sha`）でマージし、終了コード 0。`gh repo view` と GraphQL の問い合わせの後は REST だけを呼ぶ。`--dry-run` はマージを呼ばない | テスト |
| AC2 | マージ方式は、リポジトリが許可する方式が 1 つのときだけそれを使い、それ以外は断る | テスト |
| AC3 | チェックは、渡された SHA の check run と commit status を `gh pr checks` と同じバケットに分ける（success→pass、skipped・neutral→skipping、failure・error・timed_out・action_required→fail、cancelled→cancel、ほかは pending）。名前・ワークフローの名前・イベントが同じ実行は、最新のものだけを数え、同時に始まったものは悪い方を採る。その後、名前の分からないワークフローのチェックと、それと名前・イベントが同じほかのワークフローのチェックは、いちばん悪い結果だけを数える。`gh pr checks` に出ない実行（`workflow_dispatch`・`pull_request_review_comment`・`create`・`release` のイベントと、GitHub が動かす Copilot・Dependabot・Codespaces）は数えない。読みのどれかが失敗したら pending のチェックが 1 つあるとみなして待つ | テスト |
| AC4 | PR の状態（open・Draft・fork・base・head・mergeable）を `gh pr view` と同じ値で返す。`mergeable` の `null` は UNKNOWN | テスト |
| AC5 | 変更要求は、レビュアーごとの最新の APPROVED / CHANGES_REQUESTED / DISMISSED に CHANGES_REQUESTED があるかで決める。ページ送りの全件を読み、読めなければ断る | テスト |
| AC6 | レビューのスレッドは `pulls/{n}/ccr/review_threads` で読む。全スレッドが解決済みと読めたときだけ進み、読めない・配列でないときは断る | テスト |
| AC7 | PR が閉じる Issue は、GitHub が本文の HTML（`body_html`）で閉じるキーワードと印を付けた参照と、それにカンマか空白で続く参照（Markdown のリンクを除く）のうち、このリポジトリの Issue を指すもの。印の直後にリンクが無い参照は数えない。ラベルは `issues/{n}` で読み、読めなければ断る | テスト |
| AC8 | マージが失敗したとき、PR が open のままなら 1、マージ済みなら続行、状態を読めなければ 2。マージ後の push の実行が失敗なら 2 | テスト |
| AC9 | GraphQL が使える環境では、出力・終了コード・gh の呼び出しが変更前と同じ。例外は `gh repo view` が失敗した回の GraphQL の問い合わせ 1 回 | 変更前のテスト一式を `BASELINE` 付きで実行 |
| AC10 | `--yolo`・`--approved`・`--dry-run` が両方の環境で働く | 判定は merge.sh の共通部分で、AC9 の実行と AC1 の `--dry-run` |
| AC11 | `skills/issue-queue/SKILL.md` に REST で動くときの違いが書かれている | 文書を読む |
| AC12 | CI（`.github/workflows/check.yml`）が `tests/issue-queue/merge.test.sh` を実行する | CI の結果 |
| AC13 | `skills/merge-gate/SKILL.md` に、`gh pr view` が使えない環境での head と base の取り方が書かれている | 文書を読む |

## スコープ

- 対象: `skills/issue-queue/merge.sh`・`rest.sh`・`SKILL.md`、`skills/merge-gate/SKILL.md` の head と base の取り方 1 行、`tests/issue-queue/`（`merge.test.sh` と `gh` のスタブ）、CI の 1 ステップ、README の 1 行
- テストの対象は REST の応答の読み方だけ。GraphQL が使える環境、`--yolo`・`--approved` の組み合わせ、条件の順序、設定の検査は変更前からあるコードで、テストを足さない
- 対象外: 試作の `--human-approved`

## ユーザーの答え

- 「小さなスクリプトの割に重すぎる」「大きくなりすぎているのでは」: REST の読み方を別ファイルに分けて merge.sh を元の形に近づけ、テストは REST の応答の読み方だけに絞る案を示した。答えは、その案での設計と実装の依頼。両モードの組み合わせ・条件の順序・設定の検査のテストは置かない
