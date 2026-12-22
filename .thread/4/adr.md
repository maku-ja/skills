# Issue #4 設計判断

## ADR-001: REST の読み方を rest.sh に分け、断られた回だけ読み込む

### Context

REST には `viewerDefaultMergeMethod`・`closingIssuesReferences`・`reviewThreads` が無く、代わりの読み方は条件が変わる。`ccr/review_threads` はクラウドセッションにしか無いので、常に REST を使うと GraphQL が使える環境で全 PR を断る。一方、各関数の中でモードを分岐すると、merge.sh は 202 行から 358 行に増え、元の流れが読みにくくなった。

### Decision

merge.sh は GitHub の読み書きを、変更前と同じ gh の呼び出しを包んだ関数にする。`gh repo view` が失敗し GraphQL も断られたときだけ `rest.sh` を読み込み、同じ名前の関数を REST 版で定義し直す。抽象はこのファイル分割だけにする。

### Consequences

- merge.sh の変更前との差は関数の定義と読み込みの数行。REST の読み方は rest.sh にまとまる
- `npx skills add` はスキルのフォルダごとに入れるので、rest.sh は merge.sh と同じフォルダに置き、merge.sh の場所から探す
- GraphQL の問い合わせで確かめてから切り替えるので、GraphQL が使える環境で `gh repo view` が一時的に失敗しても、今と同じく `cannot read repository` で断る
- REST の読みは gh の `--jq` ではなく jq で行う。テストのスタブが応答を返すだけで済み、テストと本番で同じ jq が動く

## ADR-002: テストは REST の応答の読み方だけにし、スタブはパスごとのファイルを返す

### Context

以前のテストは、gh のオプションを解釈するスタブ（359 行）と、両モード・条件の組み合わせを網羅するケース（306 行、224 件）だった。小さなスクリプトに対して大きすぎる。誤ると危ないのは新しく書いた REST の読み方（1 人の変更要求を見落としてマージする、など）で、条件の順序やオプションの組み合わせは変更前からある。

### Decision

テストは REST の読み方だけを確かめる。スタブは `gh api` の REST のパスごとに用意したファイルを返し、オプションを解釈しない（PUT の後は別のフォルダのファイルを返す、だけを持つ）。各ケースは「マージできる PR」の応答を 1 か所変えて merge.sh を実行し、終了コードと出力を見る。

### Consequences

- GraphQL が使える環境の挙動はこのテストでは確かめない。変更前と同じであることは、以前のテスト一式を `BASELINE` 付きで 1 回実行して確かめた（`evidence.md`）
- スタブはオプションと問い合わせ文字列を見ないので、`--paginate` と `event=push` は、渡した呼び出しの記録で確かめる

## ADR-003: REST で読み切れないものは断る側に倒す

### Decision

- 解決済みと読めないスレッド（解決状態のフィールドが無い）は未解決として断る
- チェックは PR の今の head ではなく、渡された SHA のものを読む。head が動いていれば、その後の PR の状態の確かめで断る
- チェックの読みのどれかが失敗したら、pending のチェックが 1 つあるとみなす。空にすると、設定なしの `--approved` で「チェック無し」と区別できずにマージする

### Consequences

- いずれもマージしない側の違いで、終了コードは 1 のまま。断る理由の文言が GraphQL のときと違うことがある
- origin の URL から owner/repo を取れないときは、リポジトリの読みが失敗して `cannot read repository` で断る

## ADR-004: 閉じる Issue は本文の HTML にある GitHub の印から読む

### Context

`closingIssuesReferences` は REST に無い。Issue の試作と最初の版は、本文の Markdown を正規表現で走査していた。GitHub の判定と食い違い、HTML コメントやコードの中のキーワードを数え、`GH-N` の形を落とした。前者は Issue を閉じない PR を、後者は `ship:needs-human` の Issue を閉じる PR をマージさせる。

### Decision

`Accept: application/vnd.github.full+json` で返る `body_html` を読む。GitHub は、閉じると判定したキーワードに `issue-keyword` のクラスを付け、参照を Issue へのリンクにする。印の直後のリンクと、それにカンマか空白で続く参照を数える。続く参照に印は付かないが、2026 年 12 月に作られた PR では `closingIssuesReferences` に入る（rust-lang/rust-clippy#18254、kubernetes/autoscaler#10913）。続くのが Markdown のリンクなら入らない（syashin90/ai-for-developers-project-387#15）。印の直後にリンクが無いのは、見る権限の無いリポジトリの Issue への参照で、`closingIssuesReferences` にも入らない（Felix-Ruh/agconflo#151、duyquangnvx/workflows#15）。

### Consequences

- 参照の書き方（`#N`・`GH-N`・`owner/repo#N`・URL）とコメント・コードの扱いは GitHub の判定に従う
- HTML の印は API の文書に無い。印のクラスが無くなれば 1 件も拾えず、`PR closes no issue` で断る
- 2026 年 11 月中旬より前に作られた PR には、続く参照が `closingIssuesReferences` に入らないものがあり（epics-rs/epics-rs#115）、REST の方が多く数える
- 削除された Issue にも印が残ることがあり、`cannot read issue #N` で断る（php/php-src#26234）
- base がデフォルトブランチでない PR では、GraphQL は空を返し、HTML には印が付く。merge.sh はその前に base の違いで断る

## ADR-005: チェックのワークフローは名前で区別する

### Context

`gh pr checks` は、名前・ワークフローの名前・イベントが同じ実行の最新だけを数える。REST の実行の `name` は `run-name` で変わり、ワークフローの名前にならない（home-assistant/core#194630）。

### Decision

`actions/workflows` の一覧を読み、実行の `workflow_id` から名前を引く。マージ後の実行の失敗を伝える名前も同じ一覧から引き、一覧に無ければ実行の `name` を出す。

一覧に無いワークフロー（組織の必須ワークフローなど）は id で区別する。ワークフローとイベントごとに最新を残した後、一覧に無いワークフローのチェックと、それと名前・イベントが同じほかのワークフローのチェックは、いちばん悪い結果だけを数える。イベントが違うチェック（grafana/grafana#138558）と、イベントを持たない GitHub App のチェック（getsentry/sentry#135757）・commit status は、gh も別に数えるのでまとめない。悪い順は、失敗・取り消し、実行中、スキップ、成功。同時に始まった実行も同じ順で 1 つを残す（gh はどちらを残すか決まっていない）。

### Consequences

- 読みが 1 つ増える
- 一覧に無いワークフローのチェックと名前・イベントが同じチェックがあると、gh なら通る PR を断ることがある。REST が残す結果は、gh が残す同じ名前・イベントのどのチェックと比べても同じか悪いので、逆は起きない

### 変える前の案

- `workflow_id` だけで区別し、gh との違いを SKILL.md に書く: 同じ名前のワークフロー（github/gh-aw#90988）で、必須チェックが古い実行で成功し新しい実行でスキップされていると、gh は断り REST はマージする
- 一覧に無いワークフローの名前に実行の `name` を使う: `run-name` で変わるので、別のワークフローを同じものと数えて失敗を隠し、同じものを別に数えて古い成功を残す
