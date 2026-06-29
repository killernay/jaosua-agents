#!/usr/bin/env bash
# Launcher dry-run plan test. Asserts start.sh produces the correct formation plan
# WITHOUT creating any tmux session (safe alongside live infra).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
fail=0
ok()  { printf '  ok: %s\n' "$1"; }
bad() { printf '  FAIL: %s\n' "$1" >&2; fail=1; }
has() { if printf '%s' "$PLAN" | grep -qF "$1"; then ok "$2"; else bad "$2 (missing: $1)"; fi; }
eqn() { if [ "$1" = "$2" ]; then ok "$3"; else printf '  FAIL: %s (got %s want %s)\n' "$3" "$1" "$2" >&2; fail=1; fi; }

PLAN="$(bash scripts/start.sh)"

echo "== launcher dry-run plan =="
has "SESSION orchestrator=ceo workers=office" "sessions from theme.yaml"
has "PANE ceo:main.0 agent=ceo role=ceo cli=claude" "ceo on its own session, claude"
has "LAUNCH ceo:main.0 :: claude --model opus --dangerously-skip-permissions" "ceo launch cmd (opus)"
has "agent=manager role=manager cli=claude" "manager planned"
has "agent=staff6 role=staff cli=codex" "staff6 uses codex (per agents.yaml)"
has "codex --search --dangerously-bypass-approvals-and-sandbox --no-alt-screen" "codex launch flags"
eqn "$(printf '%s' "$PLAN" | grep -c '^PANE ')"  "10" "10 panes planned (ceo + manager + advisor + 7 staff)"
eqn "$(printf '%s' "$PLAN" | grep -c '^WATCH ')" "10" "a watcher per agent"
has "dry-run only" "dry-run is the safe default"

# safety: dry-run must NOT have created the sessions
if tmux has-session -t ceo 2>/dev/null || tmux has-session -t office 2>/dev/null; then
  bad "dry-run created a tmux session (must not)"
else
  ok "dry-run created no tmux session"
fi

if [ "$fail" -eq 0 ]; then echo "== launch plan OK =="; else echo "== launch plan FAILED =="; fi
exit "$fail"
