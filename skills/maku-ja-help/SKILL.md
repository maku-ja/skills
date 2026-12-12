---
name: maku-ja-help
description: maku-ja/skills のどのスキルを、どの順で使えばよいかを答える。「どのスキルを使えばいい？」「spec から PR まで何を回す？」「spec-sync と implement-audit の違いは？」のように、このスキル群の選び方・つなぎ方を聞かれたときに使う。スキルの作業そのものは行わない。
---

# maku-ja-help

ユーザーのやりたいことに合うスキルと、使う順番を答える。答えるだけで、スキルの作業は始めない。ほとんどのスキルはモデルから起動できないので、ユーザーが打つコマンド（`/spec` など）の形で示す。

## 答え方

- 候補のスキルを下の地図から選び、`../<name>/SKILL.md` を読んでから勧める。地図の一行だけで判断しない
- 一つに決まるなら一つだけ勧める。前後に回すスキルがあるときだけ順番を示す
- 似たスキルで迷うときは、違いを一文で添える
- プロジェクトの状態（`spec/` の有無、Issue・PR の有無）で答えが変わるなら、手元で確かめてから答える
- 合うスキルが無ければ、無いと答える

## 地図

### 設計する

| スキル | 使う場面 |
|---|---|
| `spec` | `spec/idea.md` から、体験設計を含めて `spec/` をゼロから作る |
| `spec-domain` | 体験側の設計はあり、技術設計（ドメイン・ユースケース・テストケース）を作る |
| `spec-revise` | 既存の `spec/` を修正指示に合わせて改訂する |
| `spec-formal` | `spec/` の技術設計を Quint でモデル検査し、反例を `spec-revise` への修正指示にまとめる |
| `spec-manual-test` | `spec/` から画面操作のテスト手順書を作る |
| `design-flow` | `spec/` を元に UI デザインを複数案から HTML で作る |
| `figma-design-flow` | 複製した Figma のデザインシステムで、`spec/` の全画面を Figma 上にデザインする |
| `figma-import` | Figma のデザインからトークンと画面の対応表を取り込む |

### 実装する

| スキル | 使う場面 |
|---|---|
| `spec-implement` | `spec/` を Manager Loop で一括実装する |
| `spec-prototype` | `spec/` をプロトタイプとして速く実装する。後で `spec-implement` で本番品質に上げる |
| `goal-implement` | 設計書なしに、要件とテンプレートから設計・実装・検証まで進める |
| `spec-to-issues` | `spec/` を縦スライスの Issue に分けて起票する |
| `issue-ship` | Issue 1 件を Ready for review の PR にする |
| `pr-revise` | 既存の PR を、レビューコメントや新しい指示に合わせて issue-ship と同じ基準で直す |

### Issue を回す

| スキル | 使う場面 |
|---|---|
| `issue-triage` | Issue の着手可否を判定し、ラベルと `ship:auto` のキューを整える |
| `issue-investigate` | Issue の未確認事項を調べて Issue に書き戻す |
| `issue-queue` | Issue を次々に `issue-ship` へ渡し、条件がそろった PR をマージする |
| `issue-dashboard` | オープン Issue の着手順と並行可否をダッシュボード Issue にまとめる |
| `merge-gate` | PR が人間のレビューなしでマージしてよい種類かを判定する |

### レビューする

| スキル | 使う場面 |
|---|---|
| `pr-comment` | PR に指摘と対応方針を Pending コメントで置いて止まる |
| `pr-review` | PR をレビューし、修正と再レビューまで回す |

`pr-review` は自分で読んで見つけた指摘を直す。人のコメントや指示を受けて直すのは `pr-revise`。

### 監査・同期する

| スキル | 使う場面 |
|---|---|
| `implement-audit` | TODO・仮実装・spec との照合で実装漏れを洗い出す（コードの完全性） |
| `architecture-audit` | レイヤー分離・依存方向などの違反を洗い出す（構造の健全性） |
| `spec-sync` | `spec/` と実装のズレを一括で同期する（ドキュメントの正確性） |
| `spec-sync-dashboard` | 区分を 1 回に 1 つずつ同期する。定期実行向け |
| `review-dashboard` | 区分を 1 回に 1 つずつ多観点でレビューする。定期実行向け |
| `manual-test` | `spec/manual-tests/` の手順書をブラウザで実行する |
| `manual-test-dashboard` | 手順書なしで、区分を 1 回に 1 つずつ探索的にテストする。定期実行向け |

### 書く・整える

| スキル | 使う場面 |
|---|---|
| `doc-style` | 仕様書・README・SKILL.md から経緯やぼかしを削る |
| `markdown-style` | Markdown の記法を整える |
| `comment-cleanup` | コード内のコメントをノイズを削って簡潔にする |

## よく使う流れ

- 新規開発: `/spec` → `/design-flow`、`/figma-design-flow`、`/figma-import` のどれか → `/spec-to-issues` → `/issue-triage` → `/issue-queue`
- PR にコメントや追加の指示が来た: `/pr-revise`
- 並行性や状態遷移が込み入った設計を確かめる: `/spec` か `/spec-domain` → `/spec-formal` → 反例があれば `/spec-revise spec/formal/findings.md` → `/spec-formal`
- 一括で作り切る: `/spec` → `/spec-implement`
- 先に動くものを見る: `/spec` → `/spec-prototype` → `/spec-implement`
- 運用中の定期実行: `/review-dashboard`、`/spec-sync-dashboard`、`/manual-test-dashboard` を `/loop` や `/schedule` で回す
