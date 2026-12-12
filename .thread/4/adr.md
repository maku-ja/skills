# Issue #4 設計判断

## ADR-001: REST の読み方を rest.sh に分け、断られた回だけ読み込む

### Context

REST には `viewerDefaultMergeMethod`・`closingIssuesReferences`・`reviewThreads` が無く、代わりの読み方は条件が変わる。`ccr/review_threads` はクラウドセッションにしか無いので、常に REST を使うと GraphQL が使える環境で全 PR を断る。一方、各関数の中でモードを分岐すると、merge.sh は 202 行から 358 行に増え、元の流れが読みにくくなった。

### Decision

merge.sh は GitHub の読み書きを、変更前と同じ gh の呼び出しを包んだ関数にする。`gh repo view` が失敗し GraphQL も断られたときだけ `rest.sh` を読み込み、同じ名前の関数を REST 版で定義し直す。抽象はこのファイル分割だけにする。

### Consequences

- merge.sh は 220 行で、変更前との差は関数の定義と読み込みの数行。REST の読み方は rest.sh（84 行）にまとまる
- `npx skills add` はスキルのフォルダごとに入れるので、rest.sh は merge.sh と同じフォルダに置き、merge.sh の場所から探す
- GraphQL の問い合わせで確かめてから切り替えるので、GraphQL が使える環境で `gh repo view` が一時的に失敗しても、今と同じく `cannot read repository` で断る
- REST の読みは gh の `--jq` ではなく jq で行う。テストのスタブが応答を返すだけで済み、テストと本番で同じ jq が動く

## ADR-002: テストは REST の応答の読み方だけにし、スタブはパスごとのファイルを返す

### Context

以前のテストは、gh のオプションを解釈するスタブ（359 行）と、両モード・条件の組み合わせを網羅するケース（306 行、224 件）だった。小さなスクリプトに対して大きすぎる。誤ると危ないのは新しく書いた REST の読み方（1 人の変更要求を見落としてマージする、など）で、条件の順序やオプションの組み合わせは変更前からある。

### Decision

テストは REST の読み方だけを確かめる。スタブは `gh api` の REST のパスごとに用意したファイルを返し、オプションを解釈しない（PUT の後は別のフォルダのファイルを返す、だけを持つ）。各ケースは「マージできる PR」の応答を 1 か所変えて merge.sh を実行し、終了コードと出力を見る。

### Consequences

- スタブ 16 行、テスト 132 行、36 件
- GraphQL が使える環境の挙動はこのテストでは確かめない。変更前と同じであることは、以前のテスト一式を `BASELINE` 付きで 1 回実行して確かめた（`evidence.md`）
- `--paginate` や `event=push` を渡していることは、スタブがオプションと問い合わせ文字列を見ないので確かめない

## ADR-003: REST で読み切れないものは断る側に倒す

### Decision

- 本文のキーワードが PR の番号・存在しない番号を指すとき、その番号を飛ばさずに `cannot read issue #N` で断る（GraphQL の `closingIssuesReferences` はそれらを含めない）
- 解決済みと読めないスレッド（解決状態のフィールドが無い）は未解決として断る
- チェックは PR の今の head ではなく、渡された SHA のものを読む。head が動いていれば、その後の PR の状態の確かめで断る

### Consequences

- いずれもマージしない側の違いで、終了コードは 1 のまま。断る理由の文言が GraphQL のときと違うことがある
- origin の URL から owner/repo を取れないときは、リポジトリの読みが失敗して `cannot read repository` で断る
