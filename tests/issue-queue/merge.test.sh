#!/usr/bin/env bash
# Tests how merge.sh reads GitHub where only REST works (skills/issue-queue/rest.sh).
# A stub gh (./gh) answers each REST path with a file, and a local bare repository stands
# in for origin. Each case changes the files of a PR that would merge, then runs merge.sh.
# Needs bash, git and jq.
#
# Usage: tests/issue-queue/merge.test.sh
#   MERGE_SH  the script under test (default: skills/issue-queue/merge.sh)
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
merge_sh=${MERGE_SH:-$here/../../skills/issue-queue/merge.sh}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$here:$PATH" GH_DIR=$tmp/gh MERGE_POLL=0 MERGE_TIMEOUT=0 MERGE_APPEAR=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

# origin o/r.git with main and PR 7, which adds one file and requires the check "test".
git init -q --bare -b main "$tmp/o/r.git"
git init -q -b main "$tmp/work" && cd "$tmp/work" || exit 1
mkdir .claude && echo '{"requiredChecks":["test"]}' >.claude/auto-merge.json
git add -A && git commit -qm base
git checkout -qb pr && echo change >a.txt && git add -A && git commit -qm change
git remote add origin "$tmp/o/r.git" && git push -q origin main pr:refs/pull/7/head || exit 1
head=$(git rev-parse pr)
msha=1111111111111111111111111111111111111111

# put <file> <json>: what the stub answers for a path. Without JSON, the path fails.
put() { rm -f "$GH_DIR/$1" && { [ $# -lt 2 ] || echo "$2" >"$GH_DIR/$1"; }; }
# edit <file> <jq-filter>: change an answer.
edit() { put "$1" "$(jq -c "$2" "$GH_DIR/$1")"; }

# body <html>: the body of the PR. closes <owner/repo/issues/n> [<type>]: how GitHub renders
# a closing keyword it honours and the reference after it.
body() { put pulls_7 "$(jq -c --arg html "$1" '.body_html = $html' "$GH_DIR/pulls_7")"; }
closes() {
  echo "<p><span class=\"issue-keyword tooltipped\" aria-label=\"This pull request closes it.\">Closes</span>" \
    "<a class=\"issue-link\" data-id=\"1\" data-hovercard-type=\"${2:-issue}\" href=\"https://github.com/$1\">ref</a></p>"
}

# The answers for a PR that merges.
fixtures() {
  rm -rf "$GH_DIR" && mkdir -p "$GH_DIR/after"
  put repo '{"full_name":"o/r","default_branch":"main","allow_merge_commit":false,"allow_squash_merge":true,"allow_rebase_merge":false}'
  put actions_runs '{"workflow_runs":[{"check_suite_id":1,"name":"ci","event":"pull_request"},{"check_suite_id":2,"name":"ci","event":"pull_request"}]}'
  put "commits_${head}_check-runs" '{"check_runs":[{"name":"test","status":"completed","conclusion":"success","check_suite":{"id":1},"started_at":"2026-01-02T00:00:00Z"}]}'
  put "commits_${head}_status" '{"statuses":[]}'
  put pulls_7 '{"state":"open","merged":false,"draft":false,"mergeable":true,
    "base":{"ref":"main","repo":{"full_name":"o/r"}},"head":{"sha":"'"$head"'","repo":{"full_name":"o/r"}}}'
  body "$(closes o/r/issues/5)"
  put pulls_7_reviews '[]'
  put pulls_7_ccr_review_threads '[]'
  put issues_5 '{"labels":[{"name":"bug"}]}'
  put pulls_7_merge '{"merged":true}'
  put after/pulls_7 '{"state":"closed","merged":true,"merge_commit_sha":"'"$msha"'"}'
  put after/actions_runs '{"workflow_runs":[{"name":"ci","status":"completed","conclusion":"success"}]}'
}

# t <name> <exit> <stdout-regex> [<merge.sh option>]: run merge.sh on the answers, then
# reset them. calls keeps the gh calls of the run.
pass=0
failed=0
fail() { failed=$((failed + 1)); echo "FAIL $*"; }
t() {
  local out code
  out=$(bash "$merge_sh" 7 "$head" ${4:-} 2>"$tmp/stderr")
  code=$?
  calls=$(cat "$GH_DIR/calls")
  if [ "$code" = "$2" ] && [[ "$out" =~ $3 ]]; then
    pass=$((pass + 1))
  else
    fail "$1: exit $code '$out', want $2 /$3/"$'\n'"$(cat "$tmp/stderr")"
  fi
  fixtures
}
check_run() {
  edit "commits_${head}_check-runs" ".check_runs += [{name: \"${3:-other}\", status: \"$1\", conclusion: $2,
    check_suite: {id: ${4:-1}}, started_at: \"${5:-2026-01-01T00:00:00Z}\"}]"
}
status() { edit "commits_${head}_status" ".statuses += [{context: \"other\", state: \"$1\"}]"; }
reviews() { put pulls_7_reviews "$(jq -c 'map({user: {login: .[0]}, state: .[1]})' <<<"$1")"; }
merged="MERGED: $msha \(1 runs passed\)"
fixtures

# A full run: after gh repo view and the GraphQL probe every call is REST, and the merge
# names the method and the head.
t merges 0 "^$merged$"
[[ "$calls" == *"-X PUT repos/o/r/pulls/7/merge -f merge_method=squash -f sha=$head"* ]] \
  && [ "$(grep -cv '^api .*repos/o/r' <<<"$calls")" = 2 ] || fail "merges: gh calls"$'\n'"$calls"
[ "$(grep -cE -- '--paginate .*/(check-runs|status|reviews|review_threads)' <<<"$calls")" = 4 ] \
  && [[ "$calls" == *"actions/runs?head_sha=$msha&event=push"* ]] || fail "merges: pages or push runs"$'\n'"$calls"
t dry-run 0 '^OK \(dry-run\): would merge #7 with --squash$' --dry-run
[[ "$calls" != *PUT* ]] || fail "dry-run: merged"
edit repo '.allow_merge_commit = true'; t two-merge-methods 1 'exactly one merge method'

# Check runs and commit statuses
check_run completed '"failure"'; t check-failed 1 'failed checks: other$'
check_run completed '"cancelled"'; t check-cancelled 1 'failed checks: other$'
for c in timed_out action_required; do check_run completed "\"$c\""; t "check-$c" 1 'failed checks: other$'; done
check_run completed '"cancelled"' test 2; t check-superseded 0 "$merged"
check_run completed '"failure"' test 2 2026-01-03T00:00:00Z; t check-rerun-fails 1 'failed checks: test$'
check_run completed '"failure"' test 3; t check-of-another-workflow 1 'failed checks: test$'
check_run in_progress null; t check-running 1 'not passed in time: other$'
check_run completed '"skipped"'; t other-check-skipped 0 "$merged"
status error; t status-error 1 'failed checks: other$'
status pending; t status-pending 1 'not passed in time: other$'
edit "commits_${head}_check-runs" '.check_runs[0].conclusion = "neutral"'; t required-check-neutral 1 'not passed in time: test$'
edit "commits_${head}_check-runs" '.check_runs = []'; edit "commits_${head}_status" '.statuses = [{context: "test", state: "success"}]'
t required-check-is-a-status 0 "$merged"
for f in "commits_${head}_status" "commits_${head}_check-runs" actions_runs; do
  put "$f"; t "unreadable-${f##*_}" 1 'not passed in time: checks that cannot be read, test$'
done

# The PR
edit pulls_7 '.state = "closed" | .merged = true'; t already-merged 1 'PR is not open$'
edit pulls_7 '.head.repo.full_name = "fork/r"'; t fork 1 'PR comes from a fork$'
edit pulls_7 '.draft = true'; t draft 1 'PR is a draft$'
edit pulls_7 '.base.ref = "dev"'; t other-base 1 'base is not main$'
edit pulls_7 '.head.sha = "2"'; t head-moved 1 'head is no longer'
edit pulls_7 '.mergeable = null'; t mergeable-unknown 1 'not mergeable: UNKNOWN$'
edit pulls_7 '.mergeable = false'; t conflicting 1 'not mergeable: CONFLICTING$'

# Change requests count per reviewer, by the latest approval, change request or dismissal.
reviews '[["a","CHANGES_REQUESTED"],["b","APPROVED"],["a","COMMENTED"]]'; t changes-requested-by-one 1 'changes requested$'
reviews '[["a","APPROVED"],["a","CHANGES_REQUESTED"]]'; t approved-then-changes 1 'changes requested$'
reviews '[["a","CHANGES_REQUESTED"],["b","CHANGES_REQUESTED"],["a","APPROVED"],["b","DISMISSED"]]'; t changes-withdrawn 0 "$merged"
# gh api --paginate prints one array per page.
reviews '[["a","APPROVED"]]'; echo '[{"user":{"login":"b"},"state":"CHANGES_REQUESTED"}]' >>"$GH_DIR/pulls_7_reviews"
t changes-on-second-page 1 'changes requested$'
put pulls_7_reviews; t reviews-unreadable 1 'cannot read PR$'

# Review threads
put pulls_7_ccr_review_threads '[{"isResolved":true},{"is_resolved":true},{"resolved":true}]'; t threads-resolved 0 "$merged"
put pulls_7_ccr_review_threads '[{"isResolved":true},{"isResolved":false}]'; t thread-unresolved 1 'unresolved review threads$'
put pulls_7_ccr_review_threads '[{"id":1}]'; t thread-resolution-unknown 1 'unresolved review threads$'
put pulls_7_ccr_review_threads '{}'; t threads-not-a-list 1 'cannot read review threads$'
put pulls_7_ccr_review_threads; t threads-unreadable 1 'cannot read review threads$'

# Issues the body closes
body "Refs <a data-hovercard-type=\"issue\" href=\"https://github.com/o/r/issues/5\">#5</a> $(closes o/x/issues/5) $(closes o/r/pull/5 pull_request)"
t closes-no-issue 1 'PR closes no issue$'
body "$(closes o/r/issues/5) $(closes O/R/issues/6)"; put issues_6 '{"labels":[{"name":"ship:needs-human"}]}'
t needs-human 1 'issue #6 has ship:needs-human$'
put issues_5; t issue-unreadable 1 'cannot read issue #5$'

# The merge and what follows
put pulls_7_merge; t merge-fails-but-merged 0 "$merged"
put pulls_7_merge; cp "$GH_DIR/pulls_7" "$GH_DIR/after/pulls_7"; t merge-fails 1 'gh pr merge failed$'
put pulls_7_merge; put after/pulls_7; t merge-result-unknown 2 'merge result unknown$'
edit after/actions_runs '.workflow_runs[0].conclusion = "failure"'; t post-merge-run-fails 2 "$msha: ci=failure$"

echo "$pass passed, $failed failed"
[ "$failed" -eq 0 ]
