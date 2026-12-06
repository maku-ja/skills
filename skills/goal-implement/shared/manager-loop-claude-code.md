# Claude Code での実行

`manager-loop-runtime.md` の goal・待機・委譲を Claude Code の機能に読み替える。Claude Code で実行するときだけ読む。他の実行環境には適用しない。`{skill}` は使う側のスキル名に置き換える。

## 対応表

| 記述 | Claude Code |
| --- | --- |
| goal 管理 | 機能なし。`plan.md` と `status.json` を台帳にし、ループの継続は Stop hook か外側のループに持たせる |
| 別エージェントの起動 | Agent ツール。Implementer と Verifier は新規エージェントとして起動する。fork は実装の文脈を引き継ぐため Verifier に使わない |
| 継続依頼・メッセージ送信 | SendMessage。同じ Implementer を継続する |
| 通知待機ツール | 背景エージェントの完了通知。待機は Monitor |
| 予算 | `claude -p` の `--max-turns` |
| goal の `blocked` | `status.json` の `terminal` を `"blocked"` にする |

## ループの継続

Manager 自身の判断でセッションを終えると、goal のない環境ではループが止まる。継続は Stop hook か外側のループに持たせる。どちらも `status.json` の `terminal` だけを見る。

### Stop hook

Manager は Claude Code で開始するたびに、利用するプロジェクトに Stop hook があるかを確認する。`.claude/settings.json` の `hooks.Stop` に `manager-loop-stop.sh {skill}` を呼ぶ項目がなければ、次の手順で入れてユーザーに報告する。`{skill}-stop.sh` を呼ぶ項目があれば、この項目に置き換える。hook の設定はスキルの配布物には含めず、プロジェクト側に置く。

1. このファイルと同じディレクトリの `manager-loop-stop.sh` を、プロジェクトの `.claude/hooks/manager-loop-stop.sh` にコピーする。既にあれば上書きする。
2. `.claude/settings.json` に次の項目を追加する。既存の `hooks` や他の `Stop` 項目は保持する。

```json
{
  "hooks": {
    "Stop": [
      {
        "hooks": [
          { "type": "command", "command": "bash .claude/hooks/manager-loop-stop.sh {skill}" }
        ]
      }
    ]
  }
}
```

追加した hook は次に Claude Code を起動したセッションから有効になる。現在のセッションでは Manager が `status.json` の `terminal` を自分で確認し、`null` の間はセッションを終えない。

スクリプトは `.{skill}/current` が指す実行ディレクトリ（無ければ `.{skill}/`）の `status.json` を読み、`terminal` が `null` の間、セッション終了をブロックして Manager を継続させる。継続回数はセッションごとに数え、`MANAGER_LOOP_MAX_CONTINUES` (既定 50) で必ず抜ける。`status.json` がなければ何もしないため、他のセッションには影響しない。スクリプトは書き換えない。Stop hook はメインエージェントの終了だけに発火し、サブエージェントには影響しない。

### 外側のループ

Stop hook を使わない場合は、シェルから再開を繰り返す。各回は新しいセッションとして `plan.md` から再開する。

```bash
status() { echo "$(cat .{skill}/current 2>/dev/null || echo .{skill})/status.json"; }
until [ "$(jq -r '.terminal' "$(status)" 2>/dev/null)" != "null" ]; do
  claude -p '/{skill} を再開する' --max-turns 200
done
```

## 終端

`terminal` が `"done"`、`"done-pending-external"`、`"blocked"` のいずれかになったら hook もループも終了する。Manager は `manager-loop-runtime.md` の「終わり方」のどれかに当たった時点でだけ `terminal` を設定する。
