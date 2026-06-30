#!/usr/bin/env bash
# stop_hook.sh — Claude Code turn-end hook. A claude-only ACCELERATOR for completion
# notification: on turn end it calls the CLI-agnostic completion authority
# (notify_completion.py), which reads this agent's report YAML `status: done|failed`
# — a STRUCTURED field, never prose (the C1 fix) — and notifies the report-sink.
#
# Completion does NOT depend on this hook: the inbox watcher calls the same authority
# each cycle, so codex (which has no Stop hook) is covered identically. This hook just
# makes claude's notification immediate instead of waiting for the next watcher tick.
#
# stdin : Claude Stop-hook JSON {"stop_hook_active": bool, ...}
# env   : JAOSUA_HOOK_AGENT_ID overrides @agent_id (for tests)
# stdout: JSON ({} approves the stop)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"

AGENT_ID="${JAOSUA_HOOK_AGENT_ID:-$(tmux display-message -t "${TMUX_PANE:-}" -p '#{@agent_id}' 2>/dev/null || true)}"
if [ -z "$AGENT_ID" ]; then echo '{}'; exit 0; fi

INPUT="$(cat || true)"

# M5: loop-break. If we are re-entering because our own previous run kept the turn
# open (stop_hook_active), exit immediately — never re-process, never infinite-block.
ACTIVE="$(printf '%s' "$INPUT" | "$PY" -c 'import sys,json
try: d=json.loads(sys.stdin.read() or "{}")
except Exception: d={}
print("1" if (isinstance(d,dict) and d.get("stop_hook_active")) else "0")' 2>/dev/null || echo 0)"
if [ "$ACTIVE" = "1" ]; then echo '{}'; exit 0; fi

# Read the structured report; notify the sink on a done/failed edge (deduped). No prose.
"$PY" "$ROOT/scripts/notify_completion.py" "$AGENT_ID" 2>/dev/null || true

echo '{}'
