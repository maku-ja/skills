# Issue #9 設計判断

## ADR-001: 「チェックが無い」は `statusCheckRollup` の空の配列で見分ける

### Context

`gh pr checks` は、チェックが無いときも読めないときも stdout が空で終了コード 1 を返す。Issue は違いを stderr の `no checks reported on the '...' branch` だけとしている。

### Decision

`gh pr checks` が失敗したら `gh pr view --json statusCheckRollup` を読み、空の配列のときだけ「チェックが無い」とする。`gh pr checks` がチェックの有無を決めるのと同じ GraphQL のフィールドで、gh の文言に依存しない。

### Consequences

- `gh pr checks` が失敗した回だけ、読みが 1 つ増える
- `gh pr checks` のエラーは、「チェックが無い」と分かった回には出さない
- 2 つの読みのどちらかでチェックが見えれば「無い」とは扱わない

## ADR-002: 読めないチェックを pending とみなす規則は merge.sh に置く

### Context

Issue は `merge.sh` の `pr_checks` を `rest.sh` と同じ形（pending のチェックを 1 件返す）にすることを挙げている。そのまま写すと、同じ規則が 2 つのファイルに載る。

### Decision

`pr_checks` は、読めなければどちらの環境でも配列を返さない。待つループが、配列でない結果を pending のチェック 1 件に置き換える。

### Consequences

- 配列かどうかは `jq -e` の終了コードでなく出力で決める。jq 1.6 は空の入力に終了コード 0 を返し、読めなかったときも、設定が無いときの設定の検査も通ってしまう
- 設定が正しいときも、読めないまま時間切れになると理由に `checks that cannot be read` が加わる。判定と終了コードは変わらない
