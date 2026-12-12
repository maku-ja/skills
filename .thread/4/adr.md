# Issue #4 設計判断

## ADR-001: 置き換えではなく、断られた回だけ REST に切り替える

### Context

Issue は「REST に置き換える（または、断られたときだけ REST に切り替える）」の 2 案を示す。REST には `viewerDefaultMergeMethod`・`closingIssuesReferences`・`reviewThreads` が無く、代わりの読み方は条件が変わる（Issue の「REST に置き換えると変わる点」）。とくに `ccr/review_threads` はクラウドセッションにしか無い。

### Decision

`gh repo view` が失敗したときだけ REST モードにする。GraphQL が使える環境では今の呼び出しのまま。

### Consequences

- 置き換えにすると、GraphQL が使える環境でもレビューのスレッドを読めずに全 PR を断り、完了条件 2（挙動が変わらない）を破る
- 呼び出しごとに GitHub を読む関数（`pr_checks`・`pr_view` など）を置き、モードの分岐はその中だけにする。REST の読み手は gh の出力と同じ形を返すので、条件の判定は両モードで 1 か所

## ADR-002: REST に切り替えるのは GraphQL も断られたときだけ

### Context

契約の読みで、`gh repo view` の失敗だけを合図にすると、GraphQL が使える環境で一時的に失敗したときに REST モードへ入り、挙動が変わると指摘された（今は `cannot read repository` で断る）。gh のエラー文言（`HTTP 403` など）で見分ける案は、クラウドセッションの実際の文言を確かめられない。

### Decision

`gh repo view` が失敗したら `gh api graphql -f query='{viewer{login}}'` を試し、通れば今と同じく `cannot read repository` で断る。断られたときだけ REST モードにする。

### Consequences

- GraphQL が使える環境では、`gh repo view` が失敗した回に GraphQL の問い合わせが 1 回増えるだけで、出力と終了コードは変わらない
- 文言に依存しないので、クラウドセッションの 403 の書式に左右されない
