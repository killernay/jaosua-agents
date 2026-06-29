#!/usr/bin/env bash
# Tests for scripts/ntfy.sh — verify dry-run capture and the unconfigured no-op.
# No network: JAOSUA_NTFY_DRYRUN=1 routes the request to a log file instead of curl.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

fail=0
ok()  { printf '  ok: %s\n' "$1"; }
bad() { printf '  FAIL: %s\n' "$1" >&2; fail=1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "== configured topic: dry-run captures topic+title+message =="
SET1="$TMP/settings_with_topic.yaml"
LOG1="$TMP/sent1.log"
cat > "$SET1" <<'YAML'
ntfy_topic: my-test-topic
some_other_key: ignored
YAML
: > "$LOG1"
JAOSUA_NTFY_DRYRUN=1 JAOSUA_NTFY_LOG="$LOG1" JAOSUA_NTFY_SETTINGS="$SET1" \
  bash scripts/ntfy.sh "hello" "Title"
rc=$?
[ "$rc" -eq 0 ] && ok "exit 0" || bad "expected exit 0, got $rc"
grep -q '^topic=my-test-topic$' "$LOG1"  && ok "topic captured"   || bad "topic not in log"
grep -q '^title=Title$'        "$LOG1"   && ok "title captured"   || bad "title not in log"
grep -q '^message=hello$'      "$LOG1"   && ok "message captured" || bad "message not in log"

echo "== no ntfy_topic: clean no-op (exit 0, nothing sent) =="
SET2="$TMP/settings_no_topic.yaml"
LOG2="$TMP/sent2.log"
cat > "$SET2" <<'YAML'
unrelated_key: value
YAML
: > "$LOG2"
JAOSUA_NTFY_DRYRUN=1 JAOSUA_NTFY_LOG="$LOG2" JAOSUA_NTFY_SETTINGS="$SET2" \
  bash scripts/ntfy.sh "hello"
rc=$?
[ "$rc" -eq 0 ] && ok "exit 0 (no-op)" || bad "expected exit 0, got $rc"
[ -s "$LOG2" ] && bad "log should be empty (nothing sent)" || ok "nothing written to log"

echo "== malformed settings YAML: FAIL LOUD (exit 1, not a silent no-op) =="
SETBAD="$TMP/settings_broken.yaml"
LOGBAD="$TMP/sentbad.log"
printf 'ntfy_topic: [unclosed\n' > "$SETBAD"
: > "$LOGBAD"
JAOSUA_NTFY_DRYRUN=1 JAOSUA_NTFY_LOG="$LOGBAD" JAOSUA_NTFY_SETTINGS="$SETBAD" \
  bash scripts/ntfy.sh "hello" 2>/dev/null
rc=$?
[ "$rc" -eq 1 ] && ok "exit 1 on malformed YAML" || bad "expected exit 1, got $rc"
[ -s "$LOGBAD" ] && bad "nothing should be sent on parse error" || ok "nothing written to log"

echo "== missing settings file: clean no-op =="
LOG3="$TMP/sent3.log"
: > "$LOG3"
JAOSUA_NTFY_DRYRUN=1 JAOSUA_NTFY_LOG="$LOG3" JAOSUA_NTFY_SETTINGS="$TMP/does_not_exist.yaml" \
  bash scripts/ntfy.sh "hello"
rc=$?
[ "$rc" -eq 0 ] && ok "exit 0 (no-op)" || bad "expected exit 0, got $rc"
[ -s "$LOG3" ] && bad "log should be empty" || ok "nothing written to log"

if [ "$fail" -eq 0 ]; then echo "== ntfy tests OK =="; else echo "== ntfy tests FAILED =="; fi
exit "$fail"
