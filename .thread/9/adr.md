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

- 設定が正しいときも、読めないまま時間切れになると理由に `checks that cannot be read` が加わる。判定と終了コードは変わらない

## ADR-003: 設定とチェックの検査は `jq -es` で入力の全体を 1 つの値として読む

### Context

jq 1.6 の `jq -e` は、空の入力に終了コード 0 を返す。読めなかったチェックも、無い設定も、検査を通ってしまう。

### Decision

`jq -es` で全体を読んでから先頭の値を検査する。空の入力は先頭の値が無いので、構文の誤りは jq が失敗するので落ちる。設定は値が 1 つであることも求める。値が 2 つあると `required` も 2 行になり、待つチェックを数えられずに進む。

### Consequences

- JSON が 2 つ並んだ `auto-merge.json` は、正しくない設定になり、自動マージを断る。変更前は `--yolo` で通っていた

### 変える前の案

`jq` の出力が `true` かどうかだけで決める: jq は先頭の値を読めた時点で `true` を出すので、`{"requiredChecks":["test"]}}` のように末尾が壊れた設定を正しい設定として扱い、自動マージに進む
