#!/usr/bin/env bash
# Write the files that are generated from others. Edit the sources, never these.
#
# - skills/<name>/shared/: copies of the files of shared/ (.md and .sh) that the
#   skill names.
#   `npx skills add` installs each skill folder on its own, so a skill can't
#   reach a folder outside itself.
# - skills/<name>/agents/openai.yaml: Codex ignores disable-model-invocation,
#   so a skill marked with it gets this file to keep Codex from invoking it.
#
# Usage: scripts/sync.sh          write the files
#        scripts/sync.sh --check  fail if a file is missing, stale or extra
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
check=false
[[ ${1:-} == --check ]] && check=true

shared_names=$(cd "$root/shared" && ls -1 | grep -E '\.(md|sh)$')

is_shared() { grep -qxF -- "$1" <<<"$shared_names"; }

# Shared files a skill's own files name as `shared/<file>.md` (or .sh), plus the shared
# files those name by bare file name, until nothing new turns up.
deps_of() {
  local dir=$1 queue name ref
  local -a seen=()
  queue=$(grep -rhoE 'shared/[a-z0-9-]+\.(md|sh)' "$dir" --exclude-dir=shared 2>/dev/null |
    sed 's#^shared/##' | sort -u || true)
  while [[ -n $queue ]]; do
    name=${queue%%$'\n'*}
    [[ $queue == *$'\n'* ]] && queue=${queue#*$'\n'} || queue=""
    is_shared "$name" || { echo "error: $dir names shared/$name, which does not exist" >&2; exit 1; }
    [[ " ${seen[*]-} " == *" $name "* ]] && continue
    seen+=("$name")
    for ref in $(grep -oE '[a-z0-9-]+\.(md|sh)' "$root/shared/$name" | sort -u); do
      is_shared "$ref" && queue+=$'\n'"$ref"
    done
    queue=${queue#$'\n'}
  done
  printf '%s\n' "${seen[@]-}" | sed '/^$/d' | sort
}

codex_policy='# Written by scripts/sync.sh from disable-model-invocation in SKILL.md. Do not edit.
policy:
  allow_implicit_invocation: false'

manual_only() {
  awk 'NR==1 { next } /^---/ { exit } { print }' "$1/SKILL.md" |
    grep -qx 'disable-model-invocation: true'
}

status=0
for dir in "$root"/skills/*/; do
  dir=${dir%/}
  skill=$(basename "$dir")

  yaml=$dir/agents/openai.yaml
  if manual_only "$dir"; then
    if $check; then
      [[ -f $yaml && $(cat "$yaml") == "$codex_policy" ]] ||
        { echo "$skill: agents/openai.yaml is missing or stale" >&2; status=1; }
    else
      mkdir -p "$dir/agents" && printf '%s\n' "$codex_policy" >"$yaml"
    fi
  elif [[ -f $yaml ]]; then
    if $check; then
      echo "$skill: agents/openai.yaml exists, but SKILL.md lets the model invoke it" >&2; status=1
    else
      rm "$yaml" && rmdir "$dir/agents" 2>/dev/null || true
    fi
  fi

  want=$(deps_of "$dir")
  if $check; then
    have=$( [[ -d $dir/shared ]] && (cd "$dir/shared" && ls -1) || true)
    if [[ "$want" != "$have" ]]; then
      echo "$skill: shared/ holds [$(echo $have)], needs [$(echo $want)]" >&2
      status=1
      continue
    fi
    for name in $want; do
      cmp -s "$root/shared/$name" "$dir/shared/$name" ||
        { echo "$skill: shared/$name differs from shared/$name at the root" >&2; status=1; }
    done
  else
    rm -rf "$dir/shared"
    [[ -z $want ]] && continue
    mkdir -p "$dir/shared"
    for name in $want; do cp "$root/shared/$name" "$dir/shared/$name"; done
  fi
done

if $check && [[ $status -ne 0 ]]; then
  echo "run scripts/sync.sh and commit the result" >&2
fi
exit $status
