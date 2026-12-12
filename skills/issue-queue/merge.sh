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
#
# Some environments, such as Claude Code cloud sessions, refuse GraphQL and the gh
# porcelain (gh repo/pr/issue/run) and let only REST through gh api. If gh repo view
# fails and GraphQL is refused too, every GitHub call of this run goes through REST.
# The REST readers below return the shapes of the gh commands they stand in for, so
# the conditions are the same in both modes.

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

rest=
if ! repo=$(gh repo view --json nameWithOwner,defaultBranchRef,viewerDefaultMergeMethod); then
  # Where GraphQL works, the failure has another cause: refuse as before.
  ! gh api graphql -f query='{viewer{login}}' >/dev/null 2>&1 || refuse "cannot read repository"
  echo "GraphQL is refused; using the REST API for this run" >&2
  rest=1
  url=$(git remote get-url origin) || refuse "cannot read repository: no origin remote"
  name=$(sed -E 's#/+$##; s#\.git$##; s#^.*[/:]([^/:]+/[^/:]+)$#\1#' <<<"$url")
  [[ "$name" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] \
    || refuse "cannot read repository: cannot parse origin $(sed -E 's#//[^/@]*@#//#' <<<"$url")"
  R="repos/$name"
  repo=$(gh api "$R") || refuse "cannot read repository"
  # viewerDefaultMergeMethod has no REST field: take the only allowed method.
  # full_name, not origin's path: a renamed repository answers under its new name.
  repo=$(jq '{nameWithOwner: .full_name, defaultBranchRef: {name: .default_branch},
    viewerDefaultMergeMethod: ([(if .allow_merge_commit then "MERGE" else empty end),
      (if .allow_squash_merge then "SQUASH" else empty end),
      (if .allow_rebase_merge then "REBASE" else empty end)] | if length == 1 then .[0] else null end)}' <<<"$repo") \
    || refuse "cannot read repository"
fi
name=$(jq -r .nameWithOwner <<<"$repo")
[ -z "$rest" ] || R="repos/$name"
base=$(jq -r .defaultBranchRef.name <<<"$repo")
case $(jq -r .viewerDefaultMergeMethod <<<"$repo") in
  MERGE) method=--merge ;;
  SQUASH) method=--squash ;;
  REBASE) method=--rebase ;;
  *) refuse "unknown merge method${rest:+ (REST needs exactly one allowed method)}" ;;
esac

# The state of a REST pull request as gh pr view names it: OPEN, CLOSED or MERGED.
rest_pr_state='if .merged then "MERGED" else .state | ascii_upcase end'

# gh pr checks --json name,bucket: the checks of the PR's current head. Buckets as gh
# sorts them; failures read as no checks.
pr_checks() {
  if [ -z "$rest" ]; then
    # gh exits non-zero for pending or failed checks; the JSON is what counts.
    gh pr checks "$pr" --json name,bucket 2>/dev/null
    return
  fi
  local head runs statuses
  head=$(gh api "$R/pulls/$pr" --jq .head.sha 2>/dev/null) \
    && runs=$(gh api --paginate "$R/commits/$head/check-runs?filter=latest&per_page=100" \
    --jq '.check_runs[] | {name, state: (if .status == "completed" then .conclusion else .status end)}' 2>/dev/null) \
    && statuses=$(gh api --paginate "$R/commits/$head/status?per_page=100" \
      --jq '.statuses[] | {name: .context, state}' 2>/dev/null) \
    || return
  jq -s 'map({name, bucket: ((.state // "") | ascii_upcase
    | if . == "SUCCESS" then "pass"
      elif . == "SKIPPED" or . == "NEUTRAL" then "skipping"
      elif IN("ERROR", "FAILURE", "TIMED_OUT", "ACTION_REQUIRED") then "fail"
      elif . == "CANCELLED" then "cancel"
      else "pending" end)})' <<<"$runs"$'\n'"$statuses"
}

# gh pr view --json state,isDraft,isCrossRepository,baseRefName,headRefOid,mergeable,
# reviewDecision,closingIssuesReferences
pr_view() {
  if [ -z "$rest" ]; then
    gh pr view "$pr" --json state,isDraft,isCrossRepository,baseRefName,headRefOid,mergeable,reviewDecision,closingIssuesReferences
    return
  fi
  local view reviews
  view=$(gh api "$R/pulls/$pr") && reviews=$(gh api --paginate "$R/pulls/$pr/reviews?per_page=100" --jq '.[]') || return
  # reviewDecision: some reviewer's latest decisive review requests changes.
  # closingIssuesReferences: issue numbers after closing keywords in the body that point
  # at this repository; closing_issues drops the pull requests among them.
  jq -n --arg name "$name" 'input as $pr | [inputs] as $reviews | $pr | {
    state: ('"$rest_pr_state"'),
    isDraft: .draft,
    isCrossRepository: (.head.repo.full_name != .base.repo.full_name),
    baseRefName: .base.ref,
    headRefOid: .head.sha,
    mergeable: (if .mergeable == null then "UNKNOWN" elif .mergeable then "MERGEABLE" else "CONFLICTING" end),
    reviewDecision: ($reviews | map(select(.state | IN("APPROVED", "CHANGES_REQUESTED", "DISMISSED")))
      | group_by(.user.login) | map(last)
      | if any(.state == "CHANGES_REQUESTED") then "CHANGES_REQUESTED" else null end),
    closingIssuesReferences: ([(.body // "")
      | scan("(?i)\\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?):? +(?:#|([\\w.-]+/[\\w.-]+)#|https://github\\.com/([\\w.-]+/[\\w.-]+)/issues/)([0-9]+)\\b")
      | select((.[0] // .[1] // $name | ascii_downcase) == ($name | ascii_downcase)) | .[2] | tonumber]
      | unique | map({number: .}))}' <<<"$view"$'\n'"$reviews"
}

# The numbers of the issues the PR closes, from the view pr_view returned.
closing_issues() {
  if [ -z "$rest" ]; then
    jq -r '.closingIssuesReferences[].number' <<<"$view"
    return 0
  fi
  local n out
  for n in $(jq -r '.closingIssuesReferences[].number' <<<"$view"); do
    # Like closingIssuesReferences, skip pull requests and numbers with no issue
    # (404 never existed, 410 deleted). gh tells the status only on stderr, so both
    # streams are read; on success the answer is the line that is exactly "issue".
    if ! out=$(gh api "$R/issues/$n" --jq 'if .pull_request then "pr" else "issue" end' 2>&1); then
      [[ "$out" =~ \(HTTP\ (404|410)\) ]] || { echo "$out" >&2; return 1; }
      continue
    fi
    ! grep -qx issue <<<"$out" || echo "$n"
  done
  return 0
}

# The state of the PR: OPEN, CLOSED or MERGED.
pr_state() {
  if [ -z "$rest" ]; then
    gh pr view "$pr" --json state --jq .state
  else
    gh api "$R/pulls/$pr" --jq "$rest_pr_state"
  fi
}

# "true" if a review thread is unresolved, "false" if none is; fails if unknown.
unresolved_threads() {
  if [ -z "$rest" ]; then
    gh api graphql -F owner="${name%/*}" -F repo="${name#*/}" -F pr="$pr" -f query='
  query($owner:String!,$repo:String!,$pr:Int!){repository(owner:$owner,name:$repo){pullRequest(number:$pr){
    reviewThreads(first:100){nodes{isResolved} pageInfo{hasNextPage}}}}}' \
      --jq '.data.repository.pullRequest.reviewThreads | (.pageInfo.hasNextPage or any(.nodes[]; .isResolved | not))'
    return
  fi
  # reviewThreads has no REST endpoint; cloud sessions serve them at ccr/review_threads.
  local threads
  threads=$(gh api "$R/pulls/$pr/ccr/review_threads") || return
  jq -r 'if type != "array" then error("not a list of threads") else
    map(if has("isResolved") then .isResolved elif has("is_resolved") then .is_resolved
      elif has("resolved") then .resolved else null end)
    | if all(type == "boolean") then any(. == false) else error("unknown resolution") end end' <<<"$threads"
}

issue_labels() {
  if [ -z "$rest" ]; then
    gh issue view "$1" --json labels --jq '.labels[].name'
  else
    gh api "$R/issues/$1" --jq '.labels[].name'
  fi
}

merge_pr() {
  if [ -z "$rest" ]; then
    gh pr merge "$pr" "$method" --match-head-commit "$sha"
  else
    gh api -X PUT "$R/pulls/$pr/merge" -f merge_method="${method#--}" -f sha="$sha" >/dev/null
  fi
}

# The merge commit's SHA, empty until the PR is merged.
merge_commit() {
  if [ -z "$rest" ]; then
    gh pr view "$pr" --json mergeCommit --jq '.mergeCommit.oid // empty'
  else
    gh api "$R/pulls/$pr" --jq 'if .merged then .merge_commit_sha // empty else empty end'
  fi
}

# gh run list --commit <sha> --event push --json status,conclusion,workflowName
push_runs() {
  if [ -z "$rest" ]; then
    gh run list --commit "$1" --event push --limit 100 --json status,conclusion,workflowName
  else
    gh api "$R/actions/runs?head_sha=$1&event=push&per_page=100" \
      --jq '[.workflow_runs[] | {status, conclusion, workflowName: .name}]'
  fi
}

git fetch -q origin "$base" "pull/$pr/head" || refuse "git fetch failed"
config=$(git show "origin/$base:.claude/auto-merge.json" 2>/dev/null) || config=
if jq -e '(.requiredChecks | type == "array" and length > 0 and all(type == "string"))
  and ((.humanPaths // []) | type == "array" and all(type == "string"))
  and ((.maxLines // 1000) | type == "number" and . > 0 and . == floor)
  and ((.level // "standard") | . == "standard" or . == "strict" or . == "yolo")' <<<"$config" >/dev/null 2>&1; then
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

# 1. Wait until every required check has appeared and nothing is pending.
waited=0
while :; do
  checks=$(pr_checks)
  jq -e 'type == "array"' <<<"$checks" >/dev/null 2>&1 || checks='[]'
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
  issues=$(closing_issues) || refuse "cannot read the issues the PR closes"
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
