#!/usr/bin/env bash
# Usage: manager-loop-stop.sh <skill>
# .<skill>/current が指す実行ディレクトリ（無ければ .<skill>/）の status.json で
# terminal が null の間、セッション終了をブロックし、Manager を継続させる。
# 継続回数はセッションごとに数え、上限で必ず抜ける。
set -eu
skill="${1:?usage: manager-loop-stop.sh <skill>}"
input="$(cat)"
session="$(printf '%s' "$input" | jq -r '.session_id // "default"')"
run="$(cat ".$skill/current" 2>/dev/null || echo ".$skill")"
status="$run/status.json"
counter=".$skill/.stop-continues.$session"
max="${MANAGER_LOOP_MAX_CONTINUES:-50}"

[ -f "$status" ] || exit 0
[ "$(jq -r '.terminal' "$status")" = "null" ] || exit 0

count=$(( $(cat "$counter" 2>/dev/null || echo 0) + 1 ))
echo "$count" > "$counter"
if [ "$count" -gt "$max" ]; then
  echo "$skill: 継続回数が上限 $max に達した。status.json の terminal を設定して終了する。" >&2
  exit 0
fi

remaining="$(jq -r '.items | to_entries | map(select(.value != "done")) | map(.key) | join(", ")' "$status")"
jq -n --arg s "$skill" --arg p "$status" --arg r "$remaining" \
  '{decision: "block", reason: ($s + " は未完了。plan.md と status.json を読み、次の一手を実行する。" + $p + " の残項目: " + $r + "。終端に達したら status.json の terminal を設定する。")}'
