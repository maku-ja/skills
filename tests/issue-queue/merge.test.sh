#!/usr/bin/env bash
# Tests how merge.sh reads GitHub where only REST works (skills/issue-queue/rest.sh), and
# how it reads gh pr checks for an approved PR.
# A stub gh (./gh) answers each REST path or gh command with a file, and a local bare
# repository stands in for origin. Each case changes the files of a PR that would merge, then
# runs merge.sh.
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

# origin o/r.git with PR 7, which adds one file, and four bases: main requires the check
# "test", no-config has no auto-merge.json, and bad-config and two-configs have an invalid one.
git init -q --bare -b main "$tmp/o/r.git"
git init -q -b main "$tmp/work" && cd "$tmp/work" || exit 1
git commit -q --allow-empty -m root && git branch no-config && mkdir .claude
echo '{"requiredChecks":["test"]}}' >.claude/auto-merge.json && git add -A && git commit -qm bad-config && git branch bad-config
echo '{"requiredChecks":["test"]} {"requiredChecks":["test"]}' >.claude/auto-merge.json
git commit -qam two-configs && git branch two-configs
echo '{"requiredChecks":["test"]}' >.claude/auto-merge.json
git add -A && git commit -qm base
git checkout -qb pr && echo change >a.txt && git add -A && git commit -qm change
git remote add origin "$tmp/o/r.git" && git push -q origin main no-config bad-config two-configs pr:refs/pull/7/head || exit 1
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
  local run='"path":".github/workflows/ci.yml","workflow_id":1,"event":"pull_request"'
  put actions_runs '{"workflow_runs":[{"check_suite_id":1,"name":"first run",'"$run"'},{"check_suite_id":2,"name":"second run",'"$run"'},
    {"check_suite_id":4,"path":".github/workflows/ci.yml","workflow_id":1,"event":"push"},
    {"check_suite_id":5,"path":"dynamic/agents/copilot-pull-request-reviewer","workflow_id":2,"event":"dynamic"}]}'
  put actions_workflows '{"workflows":[{"id":1,"name":"ci"},{"id":2,"name":"other"}]}'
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
  put after/actions_workflows '{"workflows":[{"id":1,"name":"ci"}]}'
  put after/actions_runs '{"workflow_runs":[{"workflow_id":1,"name":"run of ci","status":"completed","conclusion":"success"}]}'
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
  && [[ "$calls" == *"actions/runs?head_sha=$msha&event=push"* ]] \
  && [[ "$calls" == *"-H Accept: application/vnd.github.full+json repos/o/r/pulls/7"* ]] || fail "merges: pages, push runs or body HTML"$'\n'"$calls"
t dry-run 0 '^OK \(dry-run\): would merge #7 with --squash$' --dry-run
[[ "$calls" != *PUT* ]] || fail "dry-run: merged"
for m in merge_commit rebase_merge; do
  edit repo ".allow_squash_merge = false | .allow_$m = true"; t "method-$m" 0 "with --${m%%_*}\$" --dry-run
done
edit repo '.allow_merge_commit = true'; t two-merge-methods 1 'exactly one merge method'

# Check runs and commit statuses
check_run completed '"failure"'; t check-failed 1 'failed checks: other$'
check_run completed '"cancelled"'; t check-cancelled 1 'failed checks: other$'
for c in timed_out action_required; do check_run completed "\"$c\""; t "check-$c" 1 'failed checks: other$'; done
check_run completed '"cancelled"' test 2; t check-superseded 0 "$merged"
check_run completed '"failure"' test 2 2026-01-03T00:00:00Z; t check-rerun-fails 1 'failed checks: test$'
# Of runs that started together the worst counts, wherever it is in the answer.
together() {
  edit "commits_${head}_check-runs" ".check_runs |= map(select(.name != \"$1\"))"
  check_run "${2%-*}" "\"${2#*-}\"" "$1" 1; check_run "${3%-*}" "\"${3#*-}\"" "$1" 2; t "together-$2-$3" 1 "$4: $1\$"
}
together other completed-failure in_progress- 'failed checks'
together other completed-cancelled in_progress- 'failed checks'
together other in_progress- completed-skipped 'not passed in time'
together test completed-skipped completed-success 'not passed in time'
check_run completed '"failure"' test 4; t check-of-another-event 1 'failed checks: test$'
run_of() { put actions_runs "$(jq -c --arg path "$1" --arg event "$2" '.workflow_runs[3] += {$path, $event}' "$GH_DIR/actions_runs")"; }
run_of .github/workflows/b.yml pull_request; check_run completed '"failure"' test 5; t check-of-another-workflow 1 'failed checks: test$'
run_of .github/workflows/b.yml pull_request; check_run completed '"skipped"' test 5; t check-skipped-in-another-workflow 0 "$merged"
# gh keeps one check for two workflows of one name.
edit actions_workflows '.workflows[1].name = "ci"'
run_of .github/workflows/b.yml pull_request; check_run completed '"skipped"' test 5 2026-01-03T00:00:00Z
t check-of-a-workflow-of-the-same-name 1 'not passed in time: test$'
edit actions_workflows '.workflows[1].name = "ci"'
run_of .github/workflows/b.yml pull_request; check_run completed '"failure"' test 5; t check-superseded-by-the-same-name 0 "$merged"
edit actions_workflows 'del(.workflows[1])'
run_of .github/workflows/b.yml pull_request; check_run completed '"skipped"' test 5 2026-01-03T00:00:00Z
t check-of-an-unlisted-workflow 1 'not passed in time: test$'
edit actions_workflows 'del(.workflows[1])'
run_of .github/workflows/b.yml pull_request; check_run completed '"success"' test 5 2026-01-04T00:00:00Z
check_run completed '"failure"' test 2 2026-01-03T00:00:00Z; t check-with-an-unlisted-workflow 1 'failed checks: test$'
edit actions_workflows '.workflows = []'; check_run completed '"failure"' test 2; t check-superseded-in-an-unlisted-workflow 0 "$merged"
edit actions_workflows '.workflows = []'; check_run completed '"failure"' test 4; t check-of-another-event-unlisted 1 'failed checks: test$'
edit actions_workflows '.workflows = []'; check_run completed '"skipped"' test 4; t check-skipped-in-another-event-unlisted 0 "$merged"
edit actions_workflows '.workflows = []'; run_of .github/workflows/b.yml pull_request
check_run completed '"failure"' test 5; t check-of-another-unlisted-workflow 1 'failed checks: test$'
edit actions_workflows '.workflows = []'; check_run completed '"neutral"' test 3; t check-of-an-app-with-an-unlisted-workflow 0 "$merged"
for path in agents/a codespaces/a copilot-swe-agent/copilot dependabot/update-graph; do
  run_of "dynamic/$path" dynamic; check_run completed '"failure"' other 5; t "check-of-${path%/*}" 0 "$merged"
done
for event in workflow_dispatch pull_request_review_comment create release; do
  run_of .github/workflows/ci.yml $event; check_run completed '"failure"' other 5; t "check-of-$event" 0 "$merged"
done
run_of dynamic/github-code-scanning/codeql dynamic
check_run completed '"failure"' other 5; t check-of-codeql 1 'failed checks: other$'
check_run completed '"failure"' other 3; status success; t check-and-status-of-one-name 1 'failed checks: other$'
check_run in_progress null; t check-running 1 'not passed in time: other$'
check_run completed '"skipped"'; t other-check-skipped 0 "$merged"
status error; t status-error 1 'failed checks: other$'
status pending; t status-pending 1 'not passed in time: other$'
edit "commits_${head}_check-runs" '.check_runs[0].conclusion = "neutral"'; t required-check-neutral 1 'not passed in time: test$'
edit "commits_${head}_check-runs" '.check_runs = []'; edit "commits_${head}_status" '.statuses = [{context: "test", state: "success"}]'
t required-check-is-a-status 0 "$merged"
for f in "commits_${head}_status" "commits_${head}_check-runs" actions_runs actions_workflows; do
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
# Every array of the answer counts: gh may print one per page.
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
body "Refs <a data-hovercard-type=\"issue\" href=\"https://github.com/o/r/issues/5\">#5</a> $(closes o/x/issues/5) $(closes o/r/pull/5 pull_request) $(closes o/r/issues/5 pull_request)"
t closes-no-issue 1 'PR closes no issue$'
body "$(closes o/r/issues/5) $(closes O/R/issues/6)"; put issues_6 '{"labels":[{"name":"ship:needs-human"}]}'
t needs-human 1 'issue #6 has ship:needs-human$'
# A reference written as a Markdown link has its attributes in another order.
body "$(closes o/r/issues/5) <span class=\"issue-keyword\">closes</span>: <a href=\"https://github.com/o/r/issues/6\" data-hovercard-type=\"issue\">#6</a>"
put issues_6 '{"labels":[{"name":"ship:needs-human"}]}'; t needs-human-markdown-link 1 'issue #6 has ship:needs-human$'
a='<a class="issue-link" data-hovercard-type="issue" href="https://github.com/o/r/issues'
for sep in , ''; do
  body "<span class=\"issue-keyword\">Closes</span> $a/5\">#5</a>$sep $a/6\">#6</a>"
  put issues_6 '{"labels":[{"name":"ship:needs-human"}]}'; t "needs-human-in-a-list-$sep" 1 'issue #6 has ship:needs-human$'
done
body "<span class=\"issue-keyword\">Closes</span> $a/5\">#5</a> <a data-hovercard-type=\"issue\" href=\"https://github.com/o/r/issues/6#issue-link\">#6</a>"
put issues_6 '{"labels":[{"name":"ship:needs-human"}]}'; t markdown-link-after-a-closed-issue 0 "$merged"
body "$(closes o/r/issues/5) as in $a/6\">#6</a>"
put issues_6 '{"labels":[{"name":"ship:needs-human"}]}'; t mention-after-a-closed-issue 0 "$merged"
body "<span class=\"issue-keyword\">Closes</span> o/private#2<br> Related to $a/5\">#5</a>"
t mention-after-a-reference-without-link 1 'PR closes no issue$'
body "$(closes o/r/issues/5) <span class=\"issue-keyword\">Closes</span> o/private#2"; t reference-without-link 0 "$merged"
put issues_5; t issue-unreadable 1 'cannot read issue #5$'

# The merge and what follows
put pulls_7_merge; t merge-fails-but-merged 0 "$merged"
put pulls_7_merge; cp "$GH_DIR/pulls_7" "$GH_DIR/after/pulls_7"; t merge-fails 1 'gh pr merge failed$'
put pulls_7_merge; put after/pulls_7; t merge-result-unknown 2 'merge result unknown$'
edit after/actions_runs '.workflow_runs[0].conclusion = "failure"'; t post-merge-run-fails 2 "$msha: ci=failure$"
edit after/actions_runs '.workflow_runs[0].conclusion = "failure"'; edit after/actions_workflows '.workflows = []'
t post-merge-run-of-an-unlisted-workflow 2 "$msha: run of ci=failure$"
for f in actions_runs actions_workflows; do put "after/$f"; t "post-merge-unreadable-${f#*_}" 2 'cannot list runs$'; done

# gh pr checks of an approved PR. porcelain <base>: GraphQL and the gh porcelain work, the PR
# goes to <base>, and its checks cannot be read.
porcelain() {
  put repo_view '{"nameWithOwner":"o/r","defaultBranchRef":{"name":"'"$1"'"},"viewerDefaultMergeMethod":"SQUASH"}'
  put pr_view '{"state":"OPEN","isDraft":false,"isCrossRepository":false,"baseRefName":"'"$1"'","headRefOid":"'"$head"'","mergeable":"MERGEABLE"}'
  put api_graphql false
}
checks() { echo "[{\"name\":\"test\",\"bucket\":\"$1\"}]"; }
approved() { t "$1" "$2" "$3" "--approved --dry-run"; }
# errors <text>: what the last run left on stderr.
errors() { [ "$(cat "$tmp/stderr")" = "$1" ] || fail "stderr is not '$1'"$'\n'"$(cat "$tmp/stderr")"; }
ok='^OK \(dry-run, approved\)' unread='checks that cannot be read'
for base in no-config bad-config two-configs; do
  porcelain $base; approved "unreadable-$base" 1 "not passed in time: $unread\$"
  errors $'gh: no rollup\ngh: no pr_checks'
  porcelain $base; put rollup '{"statusCheckRollup":[]}'; approved "no-checks-$base" 0 "$ok"
  errors ''
done
porcelain no-config; put rollup '{"statusCheckRollup":[{"name":"test"}]}'; approved unreadable-with-a-check 1 "not passed in time: $unread\$"
errors 'gh: no pr_checks'
porcelain main; approved unreadable-with-config 1 "not passed in time: $unread, test\$"
porcelain main; put rollup '{"statusCheckRollup":[]}'; approved no-checks-with-config 1 'not passed in time: test$'
# Two reads.
export MERGE_POLL=1 MERGE_TIMEOUT=1
porcelain no-config; put pr_checks.next "$(checks pass)"; approved unreadable-then-pass 0 "$ok"
porcelain no-config; put pr_checks.next "$(checks fail)"; approved unreadable-then-fail 1 'failed checks: test$'
porcelain no-config; put pr_checks.next "$(checks pending)"; approved unreadable-then-pending 1 'not passed in time: test$'
porcelain no-config; put pr_checks "$(checks pending)"; : >"$GH_DIR/pr_checks.next"
approved pending-then-unreadable 1 "not passed in time: $unread\$"
porcelain no-config; put rollup.next '{"statusCheckRollup":[]}'; approved unreadable-then-no-checks 0 "$ok"

echo "$pass passed, $failed failed"
[ "$failed" -eq 0 ]
