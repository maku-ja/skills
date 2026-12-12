# Sourced by merge.sh where only REST through gh api works: reads the repository and
# redefines merge.sh's GitHub functions. Each prints what the gh command it replaces
# prints, so the conditions in merge.sh stay the same.

echo "GraphQL is refused; using the REST API for this run" >&2
# owner/repo is the end of origin's URL; anything else gives no name, and the read fails.
name=$(git remote get-url origin | sed -nE 's#^.*[/:]([A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+)$#\1#p')
repo=$(gh api "repos/${name%.git}") || refuse "cannot read repository"
# viewerDefaultMergeMethod has no REST field: take the only allowed method.
repo=$(jq '{nameWithOwner: .full_name, defaultBranchRef: {name: .default_branch},
  viewerDefaultMergeMethod: ([(if .allow_merge_commit then "MERGE" else empty end),
    (if .allow_squash_merge then "SQUASH" else empty end),
    (if .allow_rebase_merge then "REBASE" else empty end)] | if length == 1 then .[0] else null end)}' <<<"$repo")
[ "$(jq -r .viewerDefaultMergeMethod <<<"$repo")" != null ] \
  || refuse "the repository must allow exactly one merge method when only REST works"

# get <path> <filter>: every page of a path of this repository, each through jq.
get() {
  local out
  out=$(gh api --paginate "repos/$name/$1") && jq -r "$2" <<<"$out"
}

# Check runs and commit statuses of the head, in the buckets of gh pr checks.
pr_checks() {
  local runs statuses
  runs=$(get "commits/$sha/check-runs?filter=latest&per_page=100" \
    '.check_runs[] | {name, state: (if .status == "completed" then .conclusion else .status end)}') \
    && statuses=$(get "commits/$sha/status?per_page=100" '.statuses[] | {name: .context, state}') \
    || return
  jq -s 'map({name, bucket: (.state | ascii_upcase
    | if . == "SUCCESS" then "pass"
      elif . == "SKIPPED" or . == "NEUTRAL" then "skipping"
      elif IN("ERROR", "FAILURE", "TIMED_OUT", "ACTION_REQUIRED") then "fail"
      elif . == "CANCELLED" then "cancel"
      else "pending" end)})' <<<"$runs"$'\n'"$statuses"
}

# reviewDecision: whether some reviewer's latest approval, change request or dismissal
# is a change request. closingIssuesReferences: the numbers after a closing keyword in the
# body (#N, owner/repo#N or an issue URL) that point at this repository.
pr_view() {
  local view reviews
  view=$(get "pulls/$pr" .) && reviews=$(get "pulls/$pr/reviews?per_page=100" '.[]') || return
  jq -s --arg name "$name" '.[1:] as $reviews | .[0] | {
    state: (if .merged then "MERGED" else .state | ascii_upcase end),
    isDraft: .draft,
    isCrossRepository: (.head.repo.full_name != .base.repo.full_name),
    baseRefName: .base.ref,
    headRefOid: .head.sha,
    mergeable: (if .mergeable == null then "UNKNOWN" elif .mergeable then "MERGEABLE" else "CONFLICTING" end),
    reviewDecision: ($reviews | map(select(.state | IN("APPROVED", "CHANGES_REQUESTED", "DISMISSED")))
      | group_by(.user.login) | map(last)
      | if any(.state == "CHANGES_REQUESTED") then "CHANGES_REQUESTED" else null end),
    closingIssuesReferences: [.body // ""
      | scan("(?i)\\b(?:close[sd]?|fix(?:e[sd])?|resolve[sd]?):? +(?:#|([\\w.-]+/[\\w.-]+)#|https://github\\.com/([\\w.-]+/[\\w.-]+)/issues/)([0-9]+)\\b")
      | select((.[0] // .[1] // $name | ascii_downcase) == ($name | ascii_downcase)) | {number: (.[2] | tonumber)}]
  }' <<<"$view"$'\n'"$reviews"
}

# reviewThreads has no REST endpoint; cloud sessions serve them at ccr/review_threads.
# A thread whose resolution cannot be read counts as unresolved.
unresolved_threads() {
  get "pulls/$pr/ccr/review_threads" 'if type == "array"
    then all(.[]; (.isResolved // .is_resolved // .resolved) == true) | not
    else error("not a list of threads") end'
}

# The body may name a pull request after a closing keyword: that is not an issue.
issue_labels() {
  get "issues/$1" 'if .pull_request then error("a pull request") else .labels[].name end'
}

merge_pr() {
  gh api -X PUT "repos/$name/pulls/$pr/merge" -f merge_method="${method#--}" -f sha="$sha" >/dev/null
}

pr_state() { get "pulls/$pr" 'if .merged then "MERGED" else .state | ascii_upcase end'; }

merge_commit() { get "pulls/$pr" 'if .merged then .merge_commit_sha // empty else empty end'; }

push_runs() {
  get "actions/runs?head_sha=$1&event=push&per_page=100" \
    '[.workflow_runs[] | {status, conclusion, workflowName: .name}]'
}
