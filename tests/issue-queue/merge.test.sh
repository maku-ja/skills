#!/usr/bin/env bash
# Tests for skills/issue-queue/merge.sh. A stub gh (./gh) serves each scenario either
# through the gh porcelain and GraphQL (gql) or through REST only (rest), and a local
# bare repository stands in for origin. Needs bash, git, jq and python3.
#
# Usage: tests/issue-queue/merge.test.sh [case-name-filter]
#   MERGE_SH  the script under test (default: skills/issue-queue/merge.sh)
#   BASELINE  another merge.sh; gql cases also run it and require the same output,
#             exit code and gh calls, except the GraphQL probe after gh repo view fails
set -uo pipefail

here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
merge_sh=$(cd "$(dirname "${MERGE_SH:-$root/skills/issue-queue/merge.sh}")" && pwd)/$(basename "${MERGE_SH:-merge.sh}")
filter=${1:-}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export PATH="$here:$PATH" MERGE_POLL=1 MERGE_TIMEOUT=1 MERGE_APPEAR=0
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

pass=0
failed=0
msha=1111111111111111111111111111111111111111

# make_repo <variant>: origin at $tmp/<variant>/o/r.git with main and pull/7/head; a
# clone at $tmp/<variant>/work. Prints the head SHA of the PR.
make_repo() {
  local v=$1 d=$tmp/$1
  if [ -d "$d" ]; then git -C "$d/work" rev-parse pr; return; fi
  mkdir -p "$d/o" && git init -q --bare -b main "$d/o/r.git"
  git init -q -b main "$d/work" && cd "$d/work" || exit 1
  mkdir .claude
  case $v in
    noconfig) ;;
    invalid) echo '{"requiredChecks":[]}' >.claude/auto-merge.json ;;
    levelyolo) echo '{"requiredChecks":["test"],"maxLines":50,"level":"yolo"}' >.claude/auto-merge.json ;;
    *) echo '{"requiredChecks":["test"],"maxLines":50}' >.claude/auto-merge.json ;;
  esac
  echo base >README && git add -A && git commit -qm base
  git checkout -qb pr
  [ "$v" = empty ] || { mkdir src && seq 5 >src/a.txt; }
  case $v in
    big | levelyolo) seq 100 >src/big.txt ;;
    human) mkdir -p .github && echo x >.github/ci.yml ;;
    binary) printf '\0\1\2' >src/blob.bin ;;
  esac
  git add -A && git commit -qm change --allow-empty
  git checkout -q main
  if [ "$v" = behind ]; then echo more >>README && git commit -qam more; fi
  git remote add origin "$d/o/r.git"
  git push -q origin main "pr:refs/pull/7/head"
  cd "$root" || exit 1
  git -C "$d/work" rev-parse pr
}

# scenario <mode> <head> <override-json>: the default scenario with the override merged in.
scenario() {
  jq --arg mode "$1" --arg head "$2" --arg msha "$msha" '. as $o | {
    mode: $mode, number: "7", msha: $msha, methods: ["MERGE"], default_method: "MERGE",
    checks: [[{kind: "run", name: "test", status: "completed", conclusion: "success"}]],
    pr: {state: "OPEN", draft: false, cross: false, base: "main", head: $head, mergeable: ["MERGEABLE"],
         reviewDecision: null, closing: [5], body: "Fix the thing.\n\nCloses #5"},
    reviews: [], threads: [true], issues: {"5": ["bug"]}, merge: "ok",
    runs: [[{status: "completed", conclusion: "success", workflowName: "ci"}]]} * $o' <<<"$3"
}

# run <dir> <script> <args...>: runs a merge.sh in the clone; sets out, code and calls.
run() {
  local fx=$1 script=$2
  shift 2
  rm -f "$fx"/calls.log "$fx"/merged "$fx"/checks "$fx"/checks-now "$fx"/mergeable "$fx"/runs \
    "$fx"/served "$fx"/msha "$fx"/merge-requested "$fx"/merge-failed
  # shellcheck disable=SC2086 # case_env holds NAME=VALUE words for env, split on purpose
  out=$(cd "$work" && env FX="$fx" ${case_env:-} bash "$script" "$@" 2>"$fx/stderr")
  code=$?
  calls=$(cat "$fx/calls.log" 2>/dev/null)
}

# t <name> <modes> <variant> <override> <args> <exit> <output-regex> [<calls-regex>
#   [<no-calls-regex> [<stderr-regex>]]]
t() {
  local name=$1 modes=$2 variant=$3 override=$4 args=$5 want_code=$6 want_out=$7
  local want_call=${8:-} no_call=${9:-} want_err=${10:-} mode head fx
  [[ -z "$filter" || "$name" == *"$filter"* ]] || return 0
  head=$(make_repo "$variant") || exit 1
  work=$tmp/$variant/work
  for mode in $modes; do
    fx=$tmp/fx/$name.$mode
    mkdir -p "$fx"
    scenario "$mode" "$head" "${override//@HEAD/$head}" >"$fx/scenario.json"
    # shellcheck disable=SC2086 # args holds the flags of the case, split on purpose
    run "$fx" "$merge_sh" 7 "$head" $args
    local why=
    [ "$code" = "$want_code" ] || why="exit $code, want $want_code"
    [[ "$out" =~ $want_out ]] || why="$why; output '$out' does not match /$want_out/"
    [ -z "$want_call" ] || [[ "$calls" =~ $want_call ]] || why="$why; no call matches /$want_call/"
    [ -z "$no_call" ] || ! [[ "$calls" =~ $no_call ]] || why="$why; a call matches /$no_call/"
    [ -z "$want_err" ] || grep -qE "$want_err" "$fx/stderr" || why="$why; stderr does not match /$want_err/"
    grep -q '^stub: unexpected' "$fx/stderr" && why="$why; $(grep '^stub: unexpected' "$fx/stderr")"
    if [ "$mode" = gql ] && [ -n "${BASELINE:-}" ]; then
      local o=$out c=$code k
      k=$(grep -vxF 'api graphql -f query={viewer{login}}' <<<"$calls")
      # shellcheck disable=SC2086 # args holds the flags of the case, split on purpose
      run "$fx" "$BASELINE" 7 "$head" $args
      [ "$o|$c|$k" = "$out|$code|$calls" ] || why="$why; baseline differs: exit $code, '$out'"
    fi
    if [ -z "$why" ]; then
      pass=$((pass + 1))
    else
      failed=$((failed + 1))
      echo "FAIL $name [$mode]: ${why#; }"
      sed 's/^/  stderr: /' "$fx/stderr"
    fi
  done
}

both="gql rest"
merged="^MERGED: $msha \(1 runs passed\)$"
gql_only='repos/'

# Merging and exit codes
t merge "gql" default '{}' "" 0 "$merged" "pr merge 7 --merge --match-head-commit [0-9a-f]{40}" "$gql_only"
t merge "rest" default '{}' "" 0 "$merged" "(^|"$'\n'")PUT repos/o/r/pulls/7/merge "
t rest-reads-only-rest "rest" default '{}' "" 0 "$merged" "^repo view [^"$'\n'"]*"$'\n'"GRAPHQL [^"$'\n'"]*"$'\n'"GET repos/o/r"$'\n' \
  "(^|"$'\n'")(repo|pr|issue|run) .*"$'\n'".*(^|"$'\n'")(repo|pr|issue|run) |(^|"$'\n'")(pr|issue|run) |reviewThreads"
t no-post-merge-runs "$both" default '{"runs":[[]]}' "" 0 "^MERGED: $msha \(no post-merge runs\)$"
t post-merge-run-fails "$both" default '{"runs":[[{"status":"completed","conclusion":"failure","workflowName":"ci"}]]}' "" 2 "^MERGED, CHECK FAILED: $msha: ci=failure$"
t post-merge-run-waits "$both" default '{"runs":[[{"status":"in_progress","conclusion":null,"workflowName":"ci"}],[{"status":"completed","conclusion":"success","workflowName":"ci"}]]}' "" 0 "$merged"
t post-merge-run-timeout "$both" default '{"runs":[[{"status":"in_progress","conclusion":null,"workflowName":"ci"}]]}' "" 2 "runs did not finish in time$"
case_env=MERGE_APPEAR=1 t post-merge-run-appears-later "$both" default '{"runs":[[],[{"status":"completed","conclusion":"success","workflowName":"ci"}]]}' "" 0 "$merged"
t merge-fails "$both" default '{"merge":"fail"}' "" 1 "^NOT MERGED: gh pr merge failed$"
t merge-fails-but-merged "$both" default '{"merge":"fail-but-merged"}' "" 0 "$merged"

# Repository and merge method
t repo-unreadable "gql" default '{"fail":["repo"]}' "" 1 "^NOT MERGED: cannot read repository$" "graphql -f query=\{viewer" "$gql_only"
t repo-unreadable "rest" default '{"fail":["repo"]}' "" 1 "^NOT MERGED: cannot read repository$" "(^|"$'\n'")GET repos/o/r("$'\n'"|$)"
t method-squash "gql" default '{"default_method":"SQUASH","methods":["SQUASH"]}' "" 0 "$merged" "pr merge 7 --squash "
t method-squash "rest" default '{"methods":["SQUASH"]}' "" 0 "$merged" "merge_method=squash([[:space:]]|$)"
t method-rebase "rest" default '{"methods":["REBASE"]}' "--dry-run" 0 "with --rebase$"
t method-gql-ignores-allowed "gql" default '{"methods":["MERGE","SQUASH"]}' "" 0 "$merged"
t method-ambiguous "rest" default '{"methods":["MERGE","SQUASH"]}' "" 1 "^NOT MERGED: unknown merge method \(REST needs exactly one allowed method\)$"
t method-none "rest" default '{"methods":[]}' "" 1 "^NOT MERGED: unknown merge method"

# Checks (bucket as gh pr checks sorts them)
t check-failed "$both" default '{"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"failure"}]]}' "" 1 "^NOT MERGED: failed checks: test$"
t check-timed-out "$both" default '{"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"success"},{"kind":"run","name":"e2e","status":"completed","conclusion":"timed_out"}]]}' "" 1 "^NOT MERGED: failed checks: e2e$"
t check-action-required "$both" default '{"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"success"},{"kind":"run","name":"x","status":"completed","conclusion":"action_required"}]]}' "" 1 "failed checks: x$"
t check-cancelled "$both" default '{"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"cancelled"}]]}' "" 1 "failed checks: test$"
t status-failure "$both" default '{"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"success"},{"kind":"status","name":"deploy","state":"failure"}]]}' "" 1 "failed checks: deploy$"
t status-error "$both" default '{"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"success"},{"kind":"status","name":"deploy","state":"error"}]]}' "" 1 "failed checks: deploy$"
t status-pending-waits "$both" default '{"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"success"},{"kind":"status","name":"deploy","state":"pending"}],[{"kind":"run","name":"test","status":"completed","conclusion":"success"},{"kind":"status","name":"deploy","state":"success"}]]}' "" 0 "$merged"
t status-required-passes "$both" default '{"checks":[[{"kind":"status","name":"test","state":"success"}]]}' "" 0 "$merged"
t check-pending-waits "$both" default '{"checks":[[{"kind":"run","name":"test","status":"in_progress","conclusion":null}],[{"kind":"run","name":"test","status":"completed","conclusion":"success"}]]}' "" 0 "$merged"
t check-queued-timeout "$both" default '{"checks":[[{"kind":"run","name":"test","status":"queued","conclusion":null}]]}' "" 1 "^NOT MERGED: checks not passed in time: test$"
t check-other-pending-timeout "$both" default '{"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"success"},{"kind":"run","name":"lint","status":"completed","conclusion":"stale"}]]}' "" 1 "checks not passed in time: lint$"
t required-missing-timeout "$both" default '{"checks":[[{"kind":"run","name":"lint","status":"completed","conclusion":"success"}]]}' "" 1 "checks not passed in time: test$"
t required-appears-later "$both" default '{"checks":[[{"kind":"run","name":"lint","status":"completed","conclusion":"success"}],[{"kind":"run","name":"lint","status":"completed","conclusion":"success"},{"kind":"run","name":"test","status":"completed","conclusion":"success"}]]}' "" 0 "$merged"
t required-neutral-timeout "$both" default '{"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"neutral"}]]}' "" 1 "checks not passed in time: test$"
t required-skipped-timeout "$both" default '{"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"skipped"}]]}' "" 1 "checks not passed in time: test$"
t other-neutral-passes "$both" default '{"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"success"},{"kind":"run","name":"x","status":"completed","conclusion":"neutral"}]]}' "" 0 "$merged"
t check-reads-fail-partly "rest" default '{"fail":["status"]}' "" 1 "checks not passed in time: test$"
t check-runs-unreadable "rest" default '{"fail":["check-runs"],"checks":[[{"kind":"status","name":"test","state":"success"}]]}' "" 1 "checks not passed in time: test$"
t checks-of-current-head "$both" default '{"pr":{"head":"2222222222222222222222222222222222222222"},"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"failure"}]]}' "" 1 "^NOT MERGED: failed checks: test$"
t checks-head-unreadable "rest" default '{"fail":["head"]}' "" 1 "^NOT MERGED: checks not passed in time: test$"
t checks-paginated "$both" default '{"page_size":1,"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"success"},{"kind":"run","name":"lint","status":"completed","conclusion":"failure"}]]}' "" 1 "failed checks: lint$"
t statuses-paginated "$both" default '{"page_size":1,"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"success"},{"kind":"status","name":"a","state":"success"},{"kind":"status","name":"b","state":"failure"}]]}' "" 1 "failed checks: b$"
t no-checks-timeout "$both" default '{"checks":[[]]}' "" 1 "checks not passed in time: test$"

# PR state
t closed "$both" default '{"pr":{"state":"CLOSED"}}' "" 1 "^NOT MERGED: PR is not open$"
t already-merged "$both" default '{"pr":{"state":"MERGED"}}' "" 1 "^NOT MERGED: PR is not open$"
t draft "$both" default '{"pr":{"draft":true}}' "" 1 "^NOT MERGED: PR is a draft$"
t fork "$both" default '{"pr":{"cross":true}}' "" 1 "^NOT MERGED: PR comes from a fork$"
t fork-deleted "rest" default '{"pr":{"cross":"deleted"}}' "" 1 "^NOT MERGED: PR comes from a fork$"
t other-base "$both" default '{"pr":{"base":"dev"}}' "" 1 "^NOT MERGED: base is not main$"
t head-changed "$both" default '{"pr":{"head":"2222222222222222222222222222222222222222"}}' "" 1 "^NOT MERGED: head is no longer [0-9a-f]{40}$"
t conflicting "$both" default '{"pr":{"mergeable":["CONFLICTING"]}}' "" 1 "^NOT MERGED: not mergeable: CONFLICTING$"
t mergeable-unknown-then-ok "$both" default '{"pr":{"mergeable":["UNKNOWN","UNKNOWN","MERGEABLE"]}}' "" 0 "$merged"
t mergeable-unknown-then-conflicting "$both" default '{"pr":{"mergeable":["UNKNOWN","CONFLICTING"]}}' "" 1 "not mergeable: CONFLICTING$"
t mergeable-stays-unknown "$both" default '{"pr":{"mergeable":["UNKNOWN"]}}' "" 1 "not mergeable: UNKNOWN$"
t mergeable-known-on-last-read "$both" default '{"pr":{"mergeable":["UNKNOWN","UNKNOWN","UNKNOWN","UNKNOWN","UNKNOWN","MERGEABLE"]}}' "" 0 "$merged"
t mergeable-known-too-late "$both" default '{"pr":{"mergeable":["UNKNOWN","UNKNOWN","UNKNOWN","UNKNOWN","UNKNOWN","UNKNOWN","MERGEABLE"]}}' "" 1 "not mergeable: UNKNOWN$"

# Reviews
t changes-requested "$both" default '{"pr":{"reviewDecision":"CHANGES_REQUESTED"},"reviews":[["bob","APPROVED"],["alice","CHANGES_REQUESTED"]]}' "" 1 "^NOT MERGED: changes requested$"
t changes-then-commented "rest" default '{"reviews":[["alice","CHANGES_REQUESTED"],["alice","COMMENTED"]]}' "" 1 "changes requested$"
t changes-then-approved "rest" default '{"reviews":[["alice","CHANGES_REQUESTED"],["alice","APPROVED"]]}' "" 0 "$merged"
t changes-then-dismissed "rest" default '{"reviews":[["alice","CHANGES_REQUESTED"],["alice","DISMISSED"]]}' "" 0 "$merged"
t approved-then-changes "rest" default '{"reviews":[["alice","APPROVED"],["alice","CHANGES_REQUESTED"]]}' "" 1 "changes requested$"
t reviews-paginated "rest" default '{"page_size":1,"reviews":[["bob","APPROVED"],["alice","CHANGES_REQUESTED"]]}' "" 1 "changes requested$"
t reviews-unreadable "rest" default '{"fail":["reviews"]}' "" 1 "^NOT MERGED: cannot read PR$"
t many-reviews "rest" default "{\"reviews\":$(jq -nc '[range(20000) | ["reviewer-with-a-long-login-name-\(.)", "COMMENTED"]]')}" "" 0 "$merged"
t commented-only "rest" default '{"reviews":[["alice","COMMENTED"]]}' "" 0 "$merged"
t unresolved-thread "$both" default '{"threads":[true,false]}' "" 1 "^NOT MERGED: unresolved review threads$"
t no-threads "$both" default '{"threads":[]}' "" 0 "$merged"
t threads-unreadable "rest" default '{"rest_threads":"fail"}' "" 1 "^NOT MERGED: cannot read review threads$"
t threads-unknown-shape "rest" default '{"rest_threads":{"threads":[]}}' "" 1 "^NOT MERGED: cannot read review threads$"
t threads-unknown-field "rest" default '{"rest_threads":[{"isResolved":true},{"state":"open"}]}' "" 1 "^NOT MERGED: cannot read review threads$"
t threads-snake-case "rest" default '{"rest_threads":[{"is_resolved":true},{"is_resolved":false}]}' "" 1 "^NOT MERGED: unresolved review threads$"
t threads-resolved-field "rest" default '{"rest_threads":[{"resolved":true}]}' "" 0 "$merged"

# Issues the PR closes
t closes-no-issue "$both" default '{"pr":{"closing":[],"body":"Refs #5"}}' "" 1 "^NOT MERGED: PR closes no issue$"
t needs-human "$both" default '{"pr":{"closing":[5,6],"body":"Closes #5\nfixes #6"},"issues":{"6":["ship:needs-human"]}}' "" 1 "^NOT MERGED: issue #6 has ship:needs-human$"
t body-keywords "rest" default '{"pr":{"body":"Resolved: o/r#8, FIXES https://github.com/o/r/issues/9 and closes #5"},"issues":{"8":["ship:needs-human"]}}' "" 1 "issue #8 has ship:needs-human$"
t body-url "rest" default '{"pr":{"body":"fix https://github.com/O/R/issues/9"},"issues":{"9":["ship:needs-human"]}}' "" 1 "issue #9 has ship:needs-human$"
t body-other-repo "rest" default '{"pr":{"body":"Closes other/r#5 and fixes https://github.com/other/r/issues/6"}}' "" 1 "^NOT MERGED: PR closes no issue$"
t body-not-keyword "rest" default '{"pr":{"body":"unclosed #5, prefix #6, Closes#7, closes #5x"}}' "" 1 "^NOT MERGED: PR closes no issue$"
t body-every-verb "rest" default '{"pr":{"body":"close #11, closes #12, closed #13, fix #14, fixes #15, fixed #16, resolve #17, resolves #18, resolved #19"}}' "" 0 "$merged" "issues/11([[:space:]]|$).*issues/12([[:space:]]|$).*issues/13([[:space:]]|$).*issues/14([[:space:]]|$).*issues/15([[:space:]]|$).*issues/16([[:space:]]|$).*issues/17([[:space:]]|$).*issues/18([[:space:]]|$).*issues/19([[:space:]]|$)"
t body-renamed-repo "rest" default '{"full_name":"new/r","pr":{"body":"Closes new/r#6, closes o/r#5"},"issues":{"6":["ship:needs-human"]}}' "" 1 "issue #6 has ship:needs-human$"
t body-null "rest" default '{"pr":{"body":null}}' "" 1 "^NOT MERGED: PR closes no issue$"

# What changes while merge.sh waits for the checks counts: it is read after the wait.
t draft-during-wait "$both" default '{"checks":[[{"kind":"run","name":"test","status":"in_progress","conclusion":null}],[{"kind":"run","name":"test","status":"completed","conclusion":"success"}]],"later":{"pr":{"draft":true}}}' "" 1 "PR is a draft$"
t changes-during-wait "$both" default '{"checks":[[{"kind":"run","name":"test","status":"in_progress","conclusion":null}],[{"kind":"run","name":"test","status":"completed","conclusion":"success"}]],"later":{"pr":{"reviewDecision":"CHANGES_REQUESTED"},"reviews":[["a","CHANGES_REQUESTED"]]}}' "" 1 "changes requested$"
t thread-during-wait "$both" default '{"checks":[[{"kind":"run","name":"test","status":"in_progress","conclusion":null}],[{"kind":"run","name":"test","status":"completed","conclusion":"success"}]],"later":{"threads":[false]}}' "" 1 "unresolved review threads$"
t needs-human-during-wait "$both" default '{"checks":[[{"kind":"run","name":"test","status":"in_progress","conclusion":null}],[{"kind":"run","name":"test","status":"completed","conclusion":"success"}]],"later":{"issues":{"5":["ship:needs-human"]}}}' "" 1 "issue #5 has ship:needs-human$"

# Config, size, paths and levels
t no-config "$both" noconfig '{}' "" 1 "^NOT MERGED: no .claude/auto-merge.json on main$"
t behind-base "$both" behind '{}' "" 1 "^NOT MERGED: head is 1 commits behind main$"
t too-large "$both" big '{}' "" 1 "^NOT MERGED: diff too large: 105 lines \(max 50\)$"
t yolo-no-size-limit "$both" big '{}' "--yolo" 0 "$merged"
t yolo-keeps-paths "$both" human '{}' "--yolo" 1 "^NOT MERGED: human-only paths changed: .github/ci.yml $"
t human-path "$both" human '{}' "" 1 "human-only paths changed: .github/ci.yml $"
t binary "$both" binary '{}' "" 1 "^NOT MERGED: binary files changed: src/blob.bin $"
t approved-skips-human-checks "$both" big '{"pr":{"closing":[],"body":""}}' "--approved" 0 "$merged"
t approved-no-config "$both" noconfig '{"checks":[[{"kind":"run","name":"lint","status":"completed","conclusion":"success"}]]}' "--approved" 0 "$merged"
t approved-keeps-checks "$both" noconfig '{"checks":[[{"kind":"run","name":"lint","status":"completed","conclusion":"failure"}]]}' "--approved" 1 "failed checks: lint$"
t approved-keeps-pr-state "$both" human '{"pr":{"draft":true}}' "--approved" 1 "PR is a draft$"
t yolo-and-approved "$both" default '{}' "--yolo --approved" 1 "^NOT MERGED: --yolo and --approved do not go together$"

t invalid-config "$both" invalid '{}' "" 1 "^NOT MERGED: invalid .claude/auto-merge.json$"
t level-yolo-no-size-limit "$both" levelyolo '{}' "" 0 "$merged"
t empty-diff "$both" empty '{}' "" 1 "^NOT MERGED: empty diff$"
t approved-empty-diff "$both" empty '{}' "--approved" 0 "$merged"
t approved-behind-base "$both" behind '{}' "--approved" 0 "$merged"
t approved-binary "$both" binary '{}' "--approved" 0 "$merged"
t approved-no-config-waits "$both" noconfig '{"checks":[[{"kind":"run","name":"lint","status":"in_progress","conclusion":null}]]}' "--approved" 1 "checks not passed in time: lint$"
t approved-no-config-no-checks "$both" noconfig '{"checks":[[]]}' "--approved" 0 "$merged"

# Order: with several failing conditions, the first one in merge.sh's order is reported.
t order-checks-first "$both" big '{"checks":[[{"kind":"run","name":"test","status":"completed","conclusion":"failure"}]],"pr":{"draft":true,"reviewDecision":"CHANGES_REQUESTED"},"reviews":[["a","CHANGES_REQUESTED"]],"threads":[false]}' "" 1 "failed checks: test$"
t order-check-timeout-first "$both" default '{"checks":[[{"kind":"run","name":"test","status":"in_progress","conclusion":null}]],"pr":{"draft":true}}' "" 1 "checks not passed in time: test$"
t order-state-before-reviews "$both" big '{"pr":{"draft":true,"mergeable":["CONFLICTING"],"reviewDecision":"CHANGES_REQUESTED"},"reviews":[["a","CHANGES_REQUESTED"]],"threads":[false]}' "" 1 "PR is a draft$"
t order-reviews-before-threads "$both" big '{"pr":{"reviewDecision":"CHANGES_REQUESTED","closing":[],"body":""},"reviews":[["a","CHANGES_REQUESTED"]],"threads":[false]}' "" 1 "changes requested$"
t order-threads-before-issues "$both" big '{"pr":{"closing":[],"body":""},"threads":[false]}' "" 1 "unresolved review threads$"
t order-issues-before-diff "$both" big '{"pr":{"closing":[6],"body":"Closes #6"},"issues":{"6":["ship:needs-human"]}}' "" 1 "issue #6 has ship:needs-human$"
t order-behind-before-size "$both" behind '{}' "" 1 "behind main$"

# Reads that fail
t pr-unreadable "$both" default '{"fail":["pr"]}' "" 1 "^NOT MERGED: cannot read PR$"
t issue-unreadable "gql" default '{"fail":["issue"]}' "" 1 "^NOT MERGED: cannot read issue #5$"
t labels-unreadable "rest" default '{"fail":["labels"]}' "" 1 "^NOT MERGED: cannot read (issue #5|the issues the PR closes)$"
t issue-unreadable "rest" default '{"fail":["issue"]}' "" 1 "^NOT MERGED: cannot read the issues the PR closes$" "" "" "HTTP 502"
t runs-unreadable "$both" default '{"fail":["runs"]}' "" 2 "^MERGED, CHECK FAILED: cannot list runs$"
t merge-result-unknown "$both" default '{"merge":"fail","fail":["state"]}' "" 2 "^MERGED, CHECK FAILED: merge result unknown$"
t merge-ok-state-unreadable "$both" default '{"fail":["state"]}' "" 0 "$merged"
t merge-commit-missing "$both" default '{"msha":null}' "" 2 "^MERGED, CHECK FAILED: merge commit not found$"
t merge-commit-late "$both" default '{"msha_late":1}' "" 0 "$merged"
t body-missing-issue "rest" default '{"pr":{"body":"Fixes #99, closes #5"},"missing":[99]}' "" 0 "$merged"
t body-only-missing-issue "rest" default '{"pr":{"body":"Fixes #99"},"missing":[99]}' "" 1 "^NOT MERGED: PR closes no issue$"
t body-deleted-issue "rest" default '{"pr":{"body":"Fixes #98, closes #5"},"deleted":[98]}' "" 0 "$merged"
t body-noisy-issue-read "rest" default '{"pr":{"body":"Closes #6"},"noisy":[6],"issues":{"6":["ship:needs-human"]}}' "" 1 "issue #6 has ship:needs-human$"
t body-noisy-pr-read "rest" default '{"pr":{"body":"Closes #12"},"prs":[12],"noisy":[12]}' "" 1 "^NOT MERGED: PR closes no issue$"
t body-pr-ref "rest" default '{"pr":{"body":"Closes #12"},"prs":[12]}' "" 1 "^NOT MERGED: PR closes no issue$"
t body-pr-and-issue "rest" default '{"pr":{"body":"Closes #12, closes #6"},"prs":[12],"issues":{"6":["ship:needs-human"],"12":["ship:needs-human"]}}' "" 1 "issue #6 has ship:needs-human$"

# Neither mode needs a temporary directory.
case_env=TMPDIR=/nonexistent/tmp t no-tmpdir "$both" default '{"pr":{"closing":[5,6],"body":"Closes #5, fixes #6"},"missing":[6]}' "" 0 "$merged"

# Dry run
nomerge='pr merge|/merge([[:space:]]|$)'
t dry-run "$both" default '{}' "--dry-run" 0 "^OK \(dry-run\): would merge #7 with --merge$" "" "$nomerge"
t dry-run-yolo "$both" big '{}' "--yolo --dry-run" 0 "^OK \(dry-run\): would merge #7 with --merge$" "" "$nomerge"
t dry-run-approved "$both" human '{}' "--approved --dry-run" 0 "^OK \(dry-run, approved\): would merge #7 with --merge$" "" "$nomerge"
t dry-run-refuses "$both" big '{}' "--dry-run" 1 "diff too large"

# Origin URLs in REST mode: the run gets past the repository read and fails at fetch.
origin_case() {
  local name=$1 url=$2 want=$3
  [[ -z "$filter" || "origin-$name" == *"$filter"* ]] || return 0
  local head fx=$tmp/fx/origin-$name
  head=$(make_repo "origin-$name") || exit 1
  work=$tmp/origin-$name/work
  git -C "$work" remote set-url origin "$url"
  mkdir -p "$fx" && scenario rest "$head" '{}' >"$fx/scenario.json"
  run "$fx" "$merge_sh" 7 "$head" --dry-run
  if [[ "$out" =~ $want ]] && [[ "$want" == *"cannot"* || "$calls" =~ (^|$'\n')"GET repos/o/r"($'\n'|$) ]]; then
    pass=$((pass + 1))
  else
    failed=$((failed + 1))
    echo "FAIL origin-$name: output '$out', calls: $(tr '\n' '|' <<<"$calls")"
  fi
}
origin_case https "https://github.com/o/r.git" "git fetch failed"
origin_case https-no-suffix "https://github.com/o/r" "git fetch failed"
origin_case ssh "git@github.com:o/r.git" "git fetch failed"
origin_case ssh-url "ssh://git@github.com/o/r.git" "git fetch failed"
origin_case proxy "http://local_proxy@127.0.0.1:41234/git/o/r" "git fetch failed"
origin_case unparsable "not a url" "^NOT MERGED: cannot read repository: cannot parse origin not a url$"
origin_case unparsable-token "https://x-access-token:secret@example.com/" "^NOT MERGED: cannot read repository: cannot parse origin https://example.com/$"

echo "$pass passed, $failed failed"
[ "$failed" = 0 ]
