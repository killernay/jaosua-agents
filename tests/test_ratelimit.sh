#!/usr/bin/env bash
# Test the ratelimit peripheral (PRD §10.3(c) / §11 Phase 7): a REAL action, not
# just a warning. No network, no tmux, no real CLI — usage is injected via a
# deterministic JAOSUA_USAGE_FILE.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"
cd "$ROOT"

fail=0
ok()  { printf '  ok: %s\n' "$1"; }
bad() { printf '  FAIL: %s\n' "$1" >&2; fail=1; }

bash scripts/init_queue.sh >/dev/null
mkdir -p queue/.paused
# A codex agent that will RECOVER this run (codex usage is low) — its stale
# marker must be removed.
: > queue/.paused/staff6

USAGE="$(mktemp)"
cat > "$USAGE" <<'JSON'
{"claude": {"utilization": 99}, "codex": {"utilization": 10}}
JSON

echo "== critical CLI -> pause action + recovery + failover hint =="
OUT="$(JAOSUA_USAGE_FILE="$USAGE" "$PY" scripts/ratelimit.py)" \
  || bad "ratelimit.py exited nonzero"

# A claude agent (critical) must be paused.
if [ -e queue/.paused/staff1 ]; then ok "critical claude agent staff1 paused"
else bad "staff1 was not paused"; fi
# The recovered codex agent's stale marker must be removed.
if [ -e queue/.paused/staff6 ]; then bad "recovered staff6 still marked paused"
else ok "recovered codex agent staff6 unpaused"; fi

# Failover hint must name a VALID registry agent (resolved, not hardcoded).
AGENTS=" $("$PY" scripts/registry.py agents | tr '\n' ' ') "
CAND="$(printf '%s\n' "$OUT" | sed -n 's/^FAILOVER [^ ]* -> \([^ ]*\).*/\1/p' | head -1)"
if [ -n "$CAND" ]; then ok "failover hint emitted (candidate: $CAND)"
else bad "no failover hint emitted"; fi
case "$AGENTS" in *" $CAND "*) ok "failover candidate is a valid registry agent" ;;
  *) bad "failover candidate '$CAND' is not a registry agent" ;; esac
# The candidate must be on a different cli than the paused (claude) agent.
CAND_CLI="$("$PY" scripts/registry.py cli "$CAND" 2>/dev/null)"
[ "$CAND_CLI" = "codex" ] && ok "failover candidate is on a different cli ($CAND_CLI)" \
  || bad "failover candidate cli '$CAND_CLI' expected codex"

echo "== structured record written =="
if [ -f queue/.state/ratelimit.json ] \
   && "$PY" -c 'import json,sys; json.load(open("queue/.state/ratelimit.json"))' 2>/dev/null; then
  ok "queue/.state/ratelimit.json is valid JSON"
else bad "structured snapshot missing or invalid JSON"; fi

echo "== malformed usage file FAILS LOUD =="
BADF="$(mktemp)"; printf 'not json {' > "$BADF"
if JAOSUA_USAGE_FILE="$BADF" "$PY" scripts/ratelimit.py >/dev/null 2>&1; then
  bad "malformed usage file did not fail loud"
else ok "malformed usage file failed loud (nonzero exit)"; fi

echo "== stub path (no usage file) -> no action, exit 0 =="
bash scripts/init_queue.sh >/dev/null
rm -rf queue/.paused && mkdir -p queue/.paused   # clean slate: prove stub adds nothing
unset JAOSUA_USAGE_FILE
if "$PY" scripts/ratelimit.py >/dev/null 2>&1; then ok "stub path exits 0"
else bad "stub path exited nonzero"; fi
if [ -z "$(ls -A queue/.paused 2>/dev/null)" ]; then ok "stub path paused nobody (all unknown)"
else bad "stub path created a pause marker"; fi

rm -f "$USAGE" "$BADF"
if [ "$fail" -eq 0 ]; then echo "== ratelimit OK =="; else echo "== ratelimit FAILED =="; fi
exit "$fail"
