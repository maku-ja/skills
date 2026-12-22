# maku-ja/skills

spec 駆動で、設計から Issue・PR・監査までを回すエージェントスキル群。各スキルは [Agent Skills](https://agentskills.io) の形式（`skills/<name>/SKILL.md`）で、Claude Code・Codex・Cursor などで使える。スキルの本文は日本語。

## インストール

[skills CLI](https://skills.sh) で、使うスキルとエージェントを選んで入れる。

```bash
npx skills add maku-ja/skills
```

Claude では plugin としても入れられる。コマンドには `/maku-ja:spec` のように plugin 名が付く。plugin.json に `version` を書かないので、push したコミットごとに更新が届く。

- claude.ai の [Plugins](https://claude.ai/customize/plugins) で marketplace に `maku-ja/skills` を追加して有効にすると、ターミナルの Claude Code とクラウドセッションの両方に届く
- Claude Code だけで入れるなら次を実行する

```bash
/plugin marketplace add maku-ja/skills
/plugin install maku-ja@maku-ja
```

スキルを直しながら試すときは、`claude --plugin-dir <このリポジトリ>` でそのセッションだけ手元の版を読み込む。

どのスキルを使えばよいか迷ったら `maku-ja-help` に聞く。

## スキル

ほとんどのスキルは `disable-model-invocation: true` で、`/spec` のようにコマンドで呼んだときだけ動く。モデルが自分で使うのは `issue-ship`・`pr-revise`・`issue-triage`・`issue-investigate`・`doc-style`・`markdown-style`・`comment-cleanup`・`maku-ja-help` だけ。

| 区分 | スキル |
|---|---|
| 設計 | `spec`, `spec-domain`, `spec-revise`, `spec-formal`, `spec-manual-test`, `design-flow`, `figma-design-flow`, `figma-import` |
| 実装 | `spec-implement`, `spec-prototype`, `goal-implement`, `spec-to-issues`, `issue-ship`, `pr-revise` |
| Issue | `issue-triage`, `issue-investigate`, `issue-queue`, `issue-dashboard`, `merge-gate` |
| レビュー | `pr-comment`, `pr-review` |
| 監査・同期 | `implement-audit`, `architecture-audit`, `spec-sync`, `spec-sync-dashboard`, `review-dashboard`, `manual-test`, `manual-test-dashboard` |
| 文章・コメント | `doc-style`, `markdown-style`, `comment-cleanup` |
| 案内 | `maku-ja-help` |

### 一緒に入れるスキル

次のスキルはほかのスキルの SKILL.md や参照ファイルを読む。左を入れるときは右も入れる。表に無いスキルは単独で動く。

| スキル | 一緒に入れる |
|---|---|
| `spec`, `spec-domain`, `spec-revise`, `spec-formal`, `spec-implement` | `spec`, `spec-domain`, `spec-manual-test`, `implement-audit` |
| `spec-prototype` | `spec-implement`, `spec`, `spec-domain`, `spec-manual-test`, `implement-audit` |
| `spec-to-issues` | `spec`, `spec-domain`, `spec-manual-test`, `implement-audit`, `issue-dashboard` |
| `design-flow`, `figma-design-flow`, `figma-import` | `design-flow`, `figma-design-flow`, `figma-import`, `spec`, `spec-domain`, `spec-implement`, `spec-manual-test`, `implement-audit` |
| `issue-queue` | `issue-ship`, `issue-triage`, `merge-gate` |
| `issue-investigate` | `issue-triage` |
| `pr-comment` | `comment-cleanup` |
| `pr-revise` | `issue-ship` |
| `spec-sync` | `implement-audit` |
| `spec-sync-dashboard` | `spec-sync`, `implement-audit` |
| `manual-test-dashboard` | `manual-test` |
| `maku-ja-help` | 案内してほしいスキル |

## 開発

- スキル間で共有する原則と手順は `shared/` に置く。各スキルの `shared/` はそのコピーで、`scripts/sync.sh` が書く。直すのは `shared/` のほうだけ
- `disable-model-invocation: true` のスキルには、Codex 向けに `agents/openai.yaml` を `scripts/sync.sh` が書く
- SKILL.md から共有ファイルを参照するときは、スキルのフォルダからの相対パス `shared/<file>.md`（スクリプトは `shared/<file>.sh`）で書く。ほかのスキルは `../<name>/SKILL.md` で参照する
- 変更したら `scripts/sync.sh` を実行して結果もコミットする。CI は `scripts/sync.sh --check` で、コピーが古いと失敗する
- `evals/` はスキルの評価に使った fixture と結果。スキルとしてはインストールされない
- `tests/` はスキルに含まれるスクリプトのテスト。`tests/issue-queue/merge.test.sh` で、`merge.sh` が REST の応答と `gh pr checks` の結果を正しく読むことを確かめる（bash・git・jq を使う）。CI も実行する

## ライセンス

MIT
