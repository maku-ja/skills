---
name: issue-queue
description: "Issue を親セッションで次々に消化するスキル。順番・依存・並列・委譲は親が決め、各 Issue はサブエージェントの issue-ship が PR にし、条件がそろった PR をマージする。起動条件: `/issue-queue` の実行、スキル名の明示的な指定のみ。Issue の対応を頼まれただけでは自動起動しない。"
disable-model-invocation: true
---

# Issue Queue

着手できる Issue が尽きるまで、PR にして進める。手順を定めず、完了の定義・不変条件・環境の事実・予算だけを定め、段取りは親が決める。順番、依存の扱い、並列の数、委譲の切り方、トリアージをやり直す時機は親の判断。ユーザーが範囲や進め方を指定していれば従う。

親は実装も修正もしない。着手時に対象と最初の順番を短く示し、返事を待たずに始める。

## 完了の定義

対象の Issue（番号の指定が無ければ、全オープン Issue のうち着手できるもの）のそれぞれが、次のどれかになっている。

- マージされた
- PR が人間を待っている（理由を言える）
- `ship:needs-human` が付き、再開に必要なことが Issue のコメントにある
- 着手していない（理由を言える）

番号の指定が無ければ、実行中に着手できるようになった Issue（依存が解けたもの、人が起票したもの）も対象に入る。この回のサブエージェントが起票した Issue は入れない。

## 不変条件

- close 済み、`ship:needs-human`、担当者あり、オープン PR ありの Issue と、依存先がマージされていない Issue には着手しない
- マージは `merge.sh` だけで行う。`gh pr merge` を直接実行しない
- `merge.sh` を実行するのは、次がそろうときだけ
  - issue-ship の完了報告が Ready for review で、未観測の AC と残存課題が無い
  - 実装に関わっていない新しいサブエージェントの merge-gate が、その head を `auto` と判定した。`level` が `yolo` なら不要
  - ユーザーがこの回でマージを止めていない
- `merge.sh` が、base より遅れているか競合で断ったら、取り込み直させて merge-gate からやり直せる（`yolo` なら `merge.sh` から）。ほかの理由は直そうとせず、人間に残す
- `merge.sh` が終了コード 2 を返したら、着手とマージをやめてユーザーに知らせる。revert はしない
- ユーザーの返事を待って全体を止めない。issue-ship が質問を返したら、事実の問いはリポジトリで確かめて答える。ユーザーが決めることは Issue に書き、`ship:needs-human` を付けて次に進む
- issue-ship が PR を Draft で止めるか、PR を作らずに終えたら、`ship:needs-human` を付け、再開に必要なことをコメントする
- サブエージェントの中断は `shared/subagent-policy.md` に従う。途中経過だけで返ったら、同じサブエージェントに続きを頼む。同じ作業ツリーに 2 体目を起こすのは中断と決まってから

## 環境の事実

### トリアージ

着手の可否と依存は issue-triage で判定できる。サブエージェントに実行させ、キュー作成は指定しない。着手する Issue に `ship:auto` があれば外す。

### issue-ship への依頼

作業ツリーは Issue ごとに 1 つ。`git fetch origin` の後に `git wt --nocd {仮ブランチ} origin/{デフォルトブランチ}` で作る。`.env` の複製と依存のインストールが走り、`.claude/worktrees/` の下にできる。サブエージェントは `isolation: "worktree"` で起動し、`EnterWorktree` の `path` にこの作業ツリーを指定させる。

依頼には次を入れる。

- Issue 番号と、作業ツリーの絶対パス。最初にそのツリーへ入ること
- 今のブランチは仮の名前で、issue-ship の規約の名前へ `git branch -m` で付け替えてから push すること
- ユーザーには直接聞けないので、「ユーザーに聞く場面」に当たったら質問を返して止まること

### 並列

作業ツリーが分かれていても、ポート・DB・コンテナは共有する。ブラウザ観測やテストがぶつからないかは、プロジェクトの起動方法を確かめて判断する。

1 本マージすると、ほかの PR は base より遅れる。

### マージ

- `level` は `git show origin/{デフォルトブランチ}:.claude/auto-merge.json` で読む。値の意味は `../merge-gate/SKILL.md` にある
- `yolo` では merge-gate を実行しない。issue-ship の完了報告を受けてから `gh pr view {PR} --json headRefOid` で head の SHA を読み、`merge.sh` に渡す
- merge-gate は、`../merge-gate/SKILL.md` の絶対パスを渡して新しいサブエージェントに読ませる。結果は PR にコメントする
- `merge.sh` はこのスキルのディレクトリにある。対象リポジトリの中で `merge.sh {PR} {merge-gate が返した SHA}` を実行する。`--dry-run` はマージせず条件だけを確かめる。CI とマージ後の実行を待つので、バックグラウンドで実行する。同時に 2 本は実行しない
- 終了コードは、0 がマージ済み（マージコミットの push で起きた実行が成功か、実行なし）、1 がマージしていない、2 がマージ後の確認の失敗
- `.claude/auto-merge.json` が base に無いリポジトリでは、`merge.sh` はマージしない

### そのほか

- `ship:needs-human` ラベルが無いリポジトリでは、作ってから付ける
- `tools/issue-ship-loop/run.sh` と同じリポジトリで同時に回さない

## 予算

次のいずれかで新しい着手をやめる。

- 着手できる Issue が無い
- PR ができずに終わる Issue が 2 件続いた
- `merge.sh` が終了コード 2 を返した
- ユーザーが指定した上限に達した

## 完了報告

```text
issue-queue: {完走 / 停止（理由）}
- マージ: #{Issue} → PR #{番号}（merge.sh の出力）
- 人間待ちの PR: #{番号}（理由）
- needs-human: #{Issue}（再開に必要なこと）
- 未着手: #{Issue}（理由）
- 起票された Issue: {番号一覧 / なし}
```
