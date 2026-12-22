#!/usr/bin/env bash
# Merge one PR only if every mechanical condition holds, then wait for the runs
# started by the merge commit. Run inside the target repository.
# The base's .claude/auto-merge.json sets the level, and --yolo makes it yolo for
# this call. yolo drops the size limit.
#
# Usage: merge.sh <pr> <head-sha> [--yolo | --approved] [--dry-run]
#   <head-sha>  the head that merge-gate judged auto, that issue-ship reported for
#               yolo, or that the user approved
#   --approved  the user approved this head in chat: no auto-merge config, size,
#               path, issue or behind-base check; PR state and checks still apply
# Exit:  0 merged and post-merge runs passed (or none started / dry-run passed)
#        1 not merged; leave the PR to a human
#        2 merged, but the post-merge runs did not pass; stop the queue
#
# Waits up to MERGE_TIMEOUT seconds per phase; run it in the background.

poll=${MERGE_POLL:-20}
timeout=${MERGE_TIMEOUT:-1800}
appear=${MERGE_APPEAR:-180}

refuse() { echo "NOT MERGED: $*"; exit 1; }
broken() { echo "MERGED, CHECK FAILED: $*"; exit 2; }

pr=${1:-}
sha=${2:-}
[[ "$pr" =~ ^[0-9]+$ ]] || refuse "PR number required"
[[ "$sha" =~ ^[0-9a-f]{40}$ ]] || refuse "full 40-char head SHA required"
dry=
yolo=
approved=
for arg in "${@:3}"; do
  case $arg in
    --dry-run) dry=$arg ;;
    --yolo) yolo=1 ;;
    --approved) approved=1 ;;
    *) refuse "unknown argument: $arg" ;;
  esac
done
[ -z "$yolo" ] || [ -z "$approved" ] || refuse "--yolo and --approved do not go together"

# What the steps below read from and do on GitHub.
# gh pr checks fails alike when the PR has no checks and when the read fails; only an empty
# rollup means no checks. Otherwise this prints no array, and the errors go to stderr.
pr_checks() {
  local error
  { error=$(gh pr checks "$pr" --json name,bucket 2>&1 >&3) && return; } 3>&1
  if [ "$(gh pr view "$pr" --json statusCheckRollup | jq -c .statusCheckRollup)" = '[]' ]; then
    echo '[]'
  else
    echo "$error" >&2
  fi
}
pr_view() {
  gh pr view "$pr" --json state,isDraft,isCrossRepository,baseRefName,headRefOid,mergeable,reviewDecision,closingIssuesReferences
}
# "false" only if every review thread is resolved.
unresolved_threads() {
  gh api graphql -F owner="${name%/*}" -F repo="${name#*/}" -F pr="$pr" -f query='
  query($owner:String!,$repo:String!,$pr:Int!){repository(owner:$owner,name:$repo){pullRequest(number:$pr){
    reviewThreads(first:100){nodes{isResolved} pageInfo{hasNextPage}}}}}' \
    --jq '.data.repository.pullRequest.reviewThreads | (.pageInfo.hasNextPage or any(.nodes[]; .isResolved | not))'
}
issue_labels() { gh issue view "$1" --json labels --jq '.labels[].name'; }
merge_pr() { gh pr merge "$pr" "$method" --match-head-commit "$sha"; }
pr_state() { gh pr view "$pr" --json state --jq .state; }
merge_commit() { gh pr view "$pr" --json mergeCommit --jq '.mergeCommit.oid // empty'; }
push_runs() { gh run list --commit "$1" --event push --limit 100 --json status,conclusion,workflowName; }

if ! repo=$(gh repo view --json nameWithOwner,defaultBranchRef,viewerDefaultMergeMethod); then
  # Claude Code cloud sessions refuse GraphQL and gh repo/pr/issue/run and let only REST
  # through gh api: there rest.sh reads the repository and replaces the functions above.
  ! gh api graphql -f query='{viewer{login}}' >/dev/null 2>&1 || refuse "cannot read repository"
  . "$(dirname "${BASH_SOURCE[0]}")/rest.sh" || refuse "cannot read repository"
fi
name=$(jq -r .nameWithOwner <<<"$repo")
base=$(jq -r .defaultBranchRef.name <<<"$repo")
case $(jq -r .viewerDefaultMergeMethod <<<"$repo") in
  MERGE) method=--merge ;;
  SQUASH) method=--squash ;;
  REBASE) method=--rebase ;;
  *) refuse "unknown merge method" ;;
esac

git fetch -q origin "$base" "pull/$pr/head" || refuse "git fetch failed"
config=$(git show "origin/$base:.claude/auto-merge.json" 2>/dev/null) || config=
# -s, here and in step 1: without it jq 1.6 -e exits 0 for an empty input. length: a file with
# several values is invalid.
if jq -es 'length == 1 and (.[0]
  | (.requiredChecks | type == "array" and length > 0 and all(type == "string"))
  and ((.humanPaths // []) | type == "array" and all(type == "string"))
  and ((.maxLines // 1000) | type == "number" and . > 0 and . == floor)
  and ((.level // "standard") | . == "standard" or . == "strict" or . == "yolo"))' <<<"$config" >/dev/null 2>&1; then
  required=$(jq -c .requiredChecks <<<"$config")
  level=$(jq -r '.level // "standard"' <<<"$config")
elif [ -n "$approved" ]; then
  # Without a valid config, an approved PR needs every reported check to pass.
  required='[]'
  level=standard
elif [ -z "$config" ]; then
  refuse "no .claude/auto-merge.json on $base"
else
  refuse "invalid .claude/auto-merge.json"
fi
[ -z "$yolo" ] || level=yolo

# 1. Wait until every required check has appeared and nothing is pending. Checks that cannot
# be read count as pending, so they are read again and never pass for no checks.
waited=0
while :; do
  checks=$(pr_checks)
  jq -es '.[0] | type == "array"' <<<"$checks" >/dev/null 2>&1 \
    || checks='[{"name": "checks that cannot be read", "bucket": "pending"}]'
  bad=$(jq -r '[.[] | select(.bucket == "fail" or .bucket == "cancel") | .name] | join(", ")' <<<"$checks")
  [ -z "$bad" ] || refuse "failed checks: $bad"
  waiting=$(jq -r --argjson r "$required" '
    ([$r[] as $n | select(any(.[]; .name == $n and .bucket == "pass") | not) | $n]
     + [.[] | select(.bucket == "pending") | .name]) | unique | join(", ")' <<<"$checks")
  [ -n "$waiting" ] || break
  [ "$waited" -lt "$timeout" ] || refuse "checks not passed in time: $waiting"
  sleep "$poll"
  waited=$((waited + poll))
done

# 2. Read the PR state after the wait, immediately before merging.
for _ in 1 2 3 4 5 6; do
  view=$(pr_view) || refuse "cannot read PR"
  [ "$(jq -r .mergeable <<<"$view")" = UNKNOWN ] || break
  sleep "$poll"
done
[ "$(jq -r .state <<<"$view")" = OPEN ] || refuse "PR is not open"
[ "$(jq -r .isDraft <<<"$view")" = false ] || refuse "PR is a draft"
[ "$(jq -r .isCrossRepository <<<"$view")" = false ] || refuse "PR comes from a fork"
[ "$(jq -r .baseRefName <<<"$view")" = "$base" ] || refuse "base is not $base"
[ "$(jq -r .headRefOid <<<"$view")" = "$sha" ] || refuse "head is no longer $sha"
[ "$(jq -r .mergeable <<<"$view")" = MERGEABLE ] || refuse "not mergeable: $(jq -r .mergeable <<<"$view")"
[ "$(jq -r .reviewDecision <<<"$view")" != CHANGES_REQUESTED ] || refuse "changes requested"

threads=$(unresolved_threads) || refuse "cannot read review threads"
[ "$threads" = false ] || refuse "unresolved review threads"

# 3. Checks that stand in for a human. A chat approval replaces them.
if [ -z "$approved" ]; then
  issues=$(jq -r '.closingIssuesReferences[].number' <<<"$view")
  [ -n "$issues" ] || refuse "PR closes no issue"
  for n in $issues; do
    labels=$(issue_labels "$n") || refuse "cannot read issue #$n"
    ! grep -qx ship:needs-human <<<"$labels" || refuse "issue #$n has ship:needs-human"
  done

  git fetch -q origin "$base" || refuse "git fetch failed"
  behind=$(git rev-list --count "$sha..origin/$base") || refuse "cannot compare with $base"
  [ "$behind" = 0 ] || refuse "head is $behind commits behind $base"

  # Size and paths. --no-renames keeps the old path of a moved file.
  # Every pathspec is anchored with "top" so a run from a subdirectory sees the whole diff.
  range="origin/$base...$sha"
  changed=$(git diff --no-renames --name-only "$range") || refuse "cannot read the diff"
  [ -n "$changed" ] || refuse "empty diff"

  # .thread/ holds work logs: no binary or size check on them.
  own=(':(top)' ':(top,exclude).thread')
  numstat=$(git diff --no-renames --numstat "$range" -- "${own[@]}") || refuse "cannot read the diff"
  binary=$(awk -F'\t' '$1 == "-" {print $3}' <<<"$numstat")
  [ -z "$binary" ] || refuse "binary files changed: $(tr '\n' ' ' <<<"$binary")"

  # Tests and Markdown do not count toward the size limit. yolo has no size limit.
  if [ "$level" != yolo ]; then
    for p in '**/*.md' '**/__tests__/**' '**/test/**' '**/tests/**' '**/e2e/**' '**/*.test.*' '**/*.spec.*'; do
      own+=(":(top,exclude,glob)$p")
    done
    counted=$(git diff --no-renames --numstat "$range" -- "${own[@]}") || refuse "cannot read the diff"
    lines=$(awk '{n += $1 + $2} END {print n + 0}' <<<"$counted")
    max=$(jq -r '.maxLines // 1000' <<<"$config")
    [ "$lines" -le "$max" ] || refuse "diff too large: $lines lines (max $max)"
  fi

  # Agent instructions, hooks, review and merge rules, and dependencies need a human at
  # every level: package.json scripts run the required checks, and installs run locally.
  # icase: a case-insensitive filesystem loads claude.md as CLAUDE.md.
  specs=()
  for p in '**/.claude/**' '**/.agents/**' '**/.codex/**' '**/.cursor/**' '**/skills/**' '**/SKILL.md' \
    '**/CLAUDE.md' '**/AGENTS.md' '**/GEMINI.md' '**/.mcp.json' \
    '.github/**' '**/CODEOWNERS' '**/.gitattributes' '**/.husky/**' '**/.githooks/**' \
    '**/package.json' '**/pnpm-workspace.yaml' '**/bunfig.toml' '**/pnpm-lock.yaml' \
    '**/package-lock.json' '**/npm-shrinkwrap.json' '**/yarn.lock' '**/bun.lock' '**/bun.lockb'; do
    specs+=(":(top,glob,icase)$p")
  done
  while IFS= read -r p; do
    [ -z "$p" ] || specs+=(":(top,glob)$p")
  done < <(jq -r '.humanPaths // [] | .[]' <<<"$config")
  hit=$(git diff --no-renames --name-only "$range" -- "${specs[@]}") || refuse "cannot read the diff"
  [ -z "$hit" ] || refuse "human-only paths changed: $(tr '\n' ' ' <<<"$hit")"
fi

if [ "$dry" = --dry-run ]; then
  echo "OK (dry-run${approved:+, approved}): would merge #$pr with $method"
  exit 0
fi

# 4. Merge exactly the given commit.
if ! merge_pr; then
  state=$(pr_state) || broken "merge result unknown"
  [ "$state" = MERGED ] || refuse "gh pr merge failed"
fi

# 5. Wait for the push runs of the merge commit (manual and scheduled runs are not ours).
msha=
for _ in 1 2 3 4 5 6; do
  msha=$(merge_commit) && [ -n "$msha" ] && break
  sleep "$poll"
done
[ -n "$msha" ] || broken "merge commit not found"

waited=0
while :; do
  runs=$(push_runs "$msha") || broken "cannot list runs"
  count=$(jq length <<<"$runs") || broken "cannot read runs"
  if [ "$count" -eq 0 ]; then
    if [ "$waited" -ge "$appear" ]; then
      echo "MERGED: $msha (no post-merge runs)"
      exit 0
    fi
  elif [ "$(jq '[.[] | select(.status != "completed")] | length' <<<"$runs")" -eq 0 ]; then
    bad=$(jq -r '[.[] | select(.conclusion | IN("success", "skipped", "neutral") | not)
      | "\(.workflowName)=\(.conclusion)"] | join(", ")' <<<"$runs")
    [ -z "$bad" ] || broken "$msha: $bad"
    echo "MERGED: $msha ($count runs passed)"
    exit 0
  fi
  [ "$waited" -lt "$timeout" ] || broken "$msha: runs did not finish in time"
  sleep "$poll"
  waited=$((waited + poll))
done
