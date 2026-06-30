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

SESS_BEFORE="$(tmux list-sessions -F '#{session_name}' 2>/dev/null | sort)"
PLAN="$(bash scripts/start.sh)"
SESS_AFTER="$(tmux list-sessions -F '#{session_name}' 2>/dev/null | sort)"

echo "== launcher dry-run plan =="
has "SESSION orchestrator=ceo workers=office" "sessions from theme.yaml"
has "PANE ceo:main.0 agent=ceo role=ceo cli=claude" "ceo on its own session, claude"
has "LAUNCH ceo:main.0 :: claude --model opus --dangerously-skip-permissions" "ceo launch cmd (opus)"
has "agent=manager role=manager cli=claude" "manager planned"
has "agent=staff6 role=staff cli=codex" "staff6 uses codex (per agents.yaml)"
has "codex --search --dangerously-bypass-approvals-and-sandbox --dangerously-bypass-hook-trust --no-alt-screen" "codex launch flags (incl hook-trust bypass for unattended automation)"
eqn "$(printf '%s' "$PLAN" | grep -c '^PANE ')"  "10" "10 panes planned (ceo + manager + advisor + 7 staff)"
eqn "$(printf '%s' "$PLAN" | grep -c '^WATCH ')" "10" "a watcher per agent"
has "dry-run only" "dry-run is the safe default"

# safety: dry-run must not have created or changed any tmux session
if [ "$SESS_BEFORE" = "$SESS_AFTER" ]; then
  ok "dry-run changed no tmux session"
else
  bad "dry-run altered tmux sessions (before='$SESS_BEFORE' after='$SESS_AFTER')"
fi

if [ "$fail" -eq 0 ]; then echo "== launch plan OK =="; else echo "== launch plan FAILED =="; fi
exit "$fail"
