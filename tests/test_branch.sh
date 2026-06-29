#!/usr/bin/env bash
# Assert-based self-check for the branch-policy guardrail. No bats, no network.
# Proves: health() passes on the shipped config; health() FAILS LOUD when the
# config is missing/empty; the drift check is read-only, exits 0, and prints a
# report; and the age+allowed logic actually flags a stale branch.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
# shellcheck source=../lib/branch_policy.sh
. "$ROOT/lib/branch_policy.sh"

fail=0
ok()   { printf '  ok: %s\n' "$1"; }
bad()  { printf '  FAIL: %s\n' "$1" >&2; fail=1; }
has()  { case "$2" in *"$1"*) ok "$3" ;; *) bad "$3 (substring not found: $1)" ;; esac; }

echo "== health() passes on the shipped config =="
if branch_policy_health; then ok "shipped config is healthy"; else bad "shipped config rejected"; fi

echo "== health() FAILS LOUD on a missing config =="
ERR="$(mktemp)"
( export BRANCH_POLICY_CONFIG="$ROOT/config/__nope__.yaml"; branch_policy_health ) 2>"$ERR"
if [ "$?" -ne 0 ]; then ok "missing config -> non-zero"; else bad "missing config returned 0"; fi
has "NOT CONFIGURED" "$(cat "$ERR")" "missing config prints a clear warning"
rm -f "$ERR"

echo "== health() FAILS LOUD on an empty config =="
EMPTY="$(mktemp)"; : > "$EMPTY"
( export BRANCH_POLICY_CONFIG="$EMPTY"; branch_policy_health ) 2>/dev/null
if [ "$?" -ne 0 ]; then ok "empty config -> non-zero"; else bad "empty config returned 0"; fi
rm -f "$EMPTY"

echo "== drift check on THIS repo is read-only, exits 0, prints a report =="
OUT="$(branch_policy_drift_check . )"; rc=$?
if [ "$rc" -eq 0 ]; then ok "drift check exits 0"; else bad "drift check exited $rc"; fi
has "branch drift report" "$OUT" "report has a header"
has "drift=" "$OUT" "report has a drift summary"
has "allowed_long_lived" "$OUT" "main is reported as allowed"

echo "== branch_check.sh CLI runs with shipped config (no network) =="
CLI_OUT="$(bash "$ROOT/scripts/branch_check.sh" --dry-run)"; rc=$?
if [ "$rc" -eq 0 ]; then ok "branch_check.sh exits 0"; else bad "branch_check.sh exited $rc"; fi
has "branch drift report" "$CLI_OUT" "CLI prints a report"

echo "== drift LOGIC: a stale, non-allowed branch is flagged =="
TMP="$(mktemp -d)"
(
  cd "$TMP" || exit 1
  git init -q
  git symbolic-ref HEAD refs/heads/main      # pin branch name (CI default may be master)
  git config user.email t@example.com
  git config user.name test
  git config commit.gpgsign false
  git commit -q --allow-empty -m init                       # on main (allowed)
  git checkout -q -b feature/old
  GIT_AUTHOR_DATE="2020-01-01T00:00:00" GIT_COMMITTER_DATE="2020-01-01T00:00:00" \
    git commit -q --allow-empty -m stale                    # backdated -> aged
  git checkout -q main
) || bad "temp repo setup failed"
DOUT="$(branch_policy_drift_check "$TMP")"; rc=$?
if [ "$rc" -eq 0 ]; then ok "drift check on temp repo exits 0"; else bad "temp drift exited $rc"; fi
has "[DRIFT]" "$DOUT" "stale branch is flagged DRIFT"
has "feature/old" "$DOUT" "the stale branch is named"
has "stale short-lived" "$DOUT" "short_lived_pattern label applied"
has "drift=1" "$DOUT" "exactly one drifted branch"
# read-only contract: the temp repo's branches must be untouched.
case "$(git -C "$TMP" branch --format='%(refname:short)' | tr '\n' ' ')" in
  *feature/old*) ok "drift check deleted nothing (read-only)" ;;
  *) bad "feature/old vanished — module mutated the repo!" ;;
esac
rm -rf "$TMP"

if [ "$fail" -eq 0 ]; then echo "== branch OK =="; else echo "== branch FAILED =="; fi
exit "$fail"
