# Issue #9 根拠

テストは `tests/issue-queue/merge.test.sh`。

| AC | 満たすコード | テストのケース・観測 |
|---|---|---|
| AC1 | merge.sh の `pr_checks` と手順 1 のループ | `unreadable-no-config`, `unreadable-bad-config`, `unreadable-with-a-check`, `pending-then-unreadable`。gh のエラーは `errors` の確かめ |
| AC2 | 同上 | `unreadable-then-pass`, `unreadable-then-fail`, `unreadable-then-pending`, `unreadable-then-no-checks` |
| AC3 | `pr_checks` | `no-checks-no-config`, `no-checks-bad-config`、下の「実際の API」 |
| AC4 | 手順 1 のループ | `unreadable-with-config`, `no-checks-with-config`、下の「変更前との比較」 |
| AC5 | rest.sh の `pr_checks` | `unreadable-status`, `unreadable-check-runs`, `unreadable-runs`, `unreadable-workflows` と、ほかの REST のケース |
| AC6 | `skills/issue-queue/SKILL.md` の断られた PR の項目 | 文書を読んで照合 |

## 変更が届く箇所

- 手順 1 のループ（`pr_checks` の結果を受け取る唯一の箇所）: 上のテスト
- `NOT MERGED:` の理由を読む issue-queue の親: AC6
- CI と README: テストのコマンドは同じ

## 実行した結果

- `tests/issue-queue/merge.test.sh`: 93 passed, 0 failed（macOS の jq 1.7.1 と jq 1.6）。CI は jq 1.6 を用意しないので、1.6 は手元の実行だけで確かめた。`scripts/sync.sh --check`: 通過
- 変更前（da930f6）の merge.sh に `gh pr checks` のケースを実行すると、`unreadable-no-config`・`unreadable-bad-config`・`unreadable-with-a-check`・`unreadable-with-config`・`unreadable-then-fail`・`unreadable-then-pending`・`pending-then-unreadable` が失敗した。`unreadable-with-config` の違いは理由の文言だけ
- shellcheck はこの環境に無く、実行していない

### 実際の API

gh 2.106.0 で `pr_checks` を実行した。

- チェックが無い octocat/Hello-World#12030: `[]`
- 存在しない PR、接続できないプロキシ: 標準出力は空で、gh のエラーが標準エラーに出る
- 失敗したチェックがある cli/cli#15293、成功の maku-ja/skills#10: チェックの配列

### 変更前との比較

正しい設定で、`--approved`・指定なし・`--yolo` のそれぞれに `--dry-run` を付け、チェックが pass・fail・cancel・pending・skipping・0 件・読めない・読めない後に pass の 8 通りを、変更前と変更後の merge.sh で実行し、標準出力・終了コード・gh の呼び出しを比べた。違いは次の 2 つ。

- 読めないままのときの理由が `checks not passed in time: test` から `checks not passed in time: checks that cannot be read, test` になる
- `gh pr checks` が失敗した回に `gh pr view 7 --json statusCheckRollup` を呼ぶ

## 変異

merge.sh の写しに 1 つずつ入れてテストを実行し、すべてで失敗した。

- `statusCheckRollup` を読まない
- 空でない `statusCheckRollup` を「チェックが無い」とする、どんな結果も「チェックが無い」とする（2 件）
- 読めないとき、空の配列に置き換える、失敗のチェックに置き換える（2 件）
- 2 か所の `jq` の判定を、それぞれ `jq -e` の終了コードに戻す（2 件。jq 1.6 で実行）
- `gh pr checks` のエラーを出さない、「チェックが無い」ときにも出す（2 件）
