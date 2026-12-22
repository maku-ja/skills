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

# A run's own name can come from run-name; the workflow's name is in this list.
workflows() { get "actions/workflows?per_page=100" '.workflows[] | {id, title: .name}'; }

# Check runs and commit statuses of the head, in the buckets of gh pr checks. Only the latest
# run counts per name, workflow name and event, the worst one if several started together.
# Runs that gh does not list do not count: those of some events, and GitHub's own Copilot,
# Dependabot and Codespaces runs. The list of workflows lacks some, such as an organization's
# required ones; their names are unknown, so of the checks that share a name and an event with
# one of theirs only the worst counts. If a read fails, one pending check stands for all of
# them, so merge.sh waits instead of seeing no checks.
pr_checks() {
  local all
  all=$(workflows \
    && get "actions/runs?head_sha=$sha&per_page=100" '.workflow_runs[] | {suite: .check_suite_id, id: .workflow_id,
      event: (if (.event | IN("workflow_dispatch", "pull_request_review_comment", "create", "release"))
        or (.path | test("^dynamic/(agents|codespaces|copilot-[^/]*|dependabot)/")) then "unlisted" else .event end)}' \
    && get "commits/$sha/check-runs?filter=latest&per_page=100" '.check_runs[] | {name, suite: .check_suite.id,
      at: .started_at, state: (if .status == "completed" then .conclusion else .status end)}' \
    && get "commits/$sha/status?per_page=100" '.statuses[] | {name: .context, suite: "status", state}') \
    || all='{"name": "checks that cannot be read", "state": "pending"}'
  jq -s 'def worst: {pass: 0, skipping: 1, pending: 2}[.bucket] // 3;
    (map(select(.title) | {key: "\(.id)", value: .title}) | from_entries) as $title
    | (map(select(.event) | {key: "\(.suite)", value: [$title["\(.id)"] // .id, .event]})
      | from_entries + {status: ["status"]}) as $workflow
    | map(select(.name) | .workflow = $workflow["\(.suite)"] | select(.workflow[1] != "unlisted"))
    | map(.bucket = (.state | ascii_upcase
      | if . == "SUCCESS" then "pass"
        elif . == "SKIPPED" or . == "NEUTRAL" then "skipping"
        elif IN("ERROR", "FAILURE", "TIMED_OUT", "ACTION_REQUIRED") then "fail"
        elif . == "CANCELLED" then "cancel"
        else "pending" end))
    | group_by([.name, .workflow]) | map(max_by([.at // "9", worst]))
    | group_by([.name, .workflow[1]]) | map(if any(.workflow[0] | type == "number") then max_by(worst) else .[] end | {name, bucket})' <<<"$all"
}

# reviewDecision: whether some reviewer's latest approval, change request or dismissal
# is a change request. closingIssuesReferences: GitHub marks the closing keywords it honours
# in the body's HTML; the issues of this repository in the link right after each, and in the
# references listed after that with commas or spaces. A Markdown link (no issue-link class)
# does not continue a list, and a reference that GitHub cannot open is no link.
pr_view() {
  local view reviews
  view=$(gh api -H "Accept: application/vnd.github.full+json" "repos/$name/pulls/$pr") \
    && reviews=$(get "pulls/$pr/reviews?per_page=100" '.[]') || return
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
    closingIssuesReferences: [.body_html // "" | split("<span[^>]*issue-keyword[^>]*>"; null)[1:][]
      | select(test("^[^<]*</span>[\\s:]*<a ")) | sub("</a>(?!\\s*,?\\s*<a [^>]*class=\"[^\"]*issue-link)[\\s\\S]*"; "") | scan("<a [^>]*>")
      | select(contains("data-hovercard-type=\"issue\""))
      | scan(" href=\"https://github\\.com/([^/\"]+/[^/\"]+)/issues/([0-9]+)")
      | select((.[0] | ascii_downcase) == ($name | ascii_downcase)) | {number: (.[1] | tonumber)}]
  }' <<<"$view"$'\n'"$reviews"
}

# reviewThreads has no REST endpoint; cloud sessions serve them at ccr/review_threads.
# A thread whose resolution cannot be read counts as unresolved.
unresolved_threads() {
  get "pulls/$pr/ccr/review_threads" 'if type == "array"
    then all(.[]; (.isResolved // .is_resolved // .resolved) == true) | not
    else error("not a list of threads") end'
}

issue_labels() { get "issues/$1" '.labels[].name'; }

merge_pr() {
  gh api -X PUT "repos/$name/pulls/$pr/merge" -f merge_method="${method#--}" -f sha="$sha" >/dev/null
}

pr_state() { get "pulls/$pr" 'if .merged then "MERGED" else .state | ascii_upcase end'; }

merge_commit() { get "pulls/$pr" 'if .merged then .merge_commit_sha // empty else empty end'; }

push_runs() {
  local all
  all=$(workflows && get "actions/runs?head_sha=$1&event=push&per_page=100" \
    '.workflow_runs[] | {status, conclusion, id: .workflow_id, name}') || return
  jq -s '(map(select(.title) | {key: "\(.id)", value: .title}) | from_entries) as $title
    | map(select(.status) | {status, conclusion, workflowName: ($title["\(.id)"] // .name)})' <<<"$all"
}
