#!/usr/bin/env bash
# stop_hook.sh — turn-end hook. Detects a STRUCTURED completion sentinel and
# notifies the report-sink. This is the keystone fix (PRD §10.5): the reference
# greped Japanese prose (任務完了 ...) to detect completion, which breaks silently
# for any other wording. Here we match a fixed ASCII sentinel WE control:
#     <<DONE:task_id>>   or   <<ERROR:task_id>>
# Human prose NEVER triggers a notification.
#
# stdin : Claude Stop-hook JSON {"last_assistant_message": "...", ...}
# env   : JAOSUA_HOOK_AGENT_ID overrides @agent_id (for tests)
# stdout: JSON ({} approves the stop)
set -euo pipefail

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

MSG="$(printf '%s' "$INPUT" | "$PY" -c 'import sys,json
try:
    d = json.loads(sys.stdin.read() or "{}")
except Exception:
    d = {}
print(d.get("last_assistant_message","") if isinstance(d, dict) else "")' 2>/dev/null || true)"

# Structured sentinel only — a fixed ASCII token, not human language.
SENTINEL="$(printf '%s' "$MSG" | grep -oE '<<(DONE|ERROR):[A-Za-z0-9_]+>>' | tail -1 || true)"
if [ -z "$SENTINEL" ]; then echo '{}'; exit 0; fi

KIND="$(printf '%s' "$SENTINEL" | sed -E 's/^<<(DONE|ERROR):.*/\1/')"
TASK_ID="$(printf '%s' "$SENTINEL" | sed -E 's/^<<(DONE|ERROR):([A-Za-z0-9_]+)>>/\2/')"

SINK="$("$PY" "$ROOT/scripts/registry.py" report-sink || true)"
# Don't self-notify (sink completing its own task goes up a level — later phase).
if [ -z "$SINK" ] || [ "$SINK" = "$AGENT_ID" ]; then echo '{}'; exit 0; fi

# Dedupe: notify a given (agent, task, kind) at most once.
NOTIFIED_DIR="$ROOT/queue/.notified"; mkdir -p "$NOTIFIED_DIR"
STAMP="$NOTIFIED_DIR/${AGENT_ID}_${TASK_ID}_${KIND}"
if [ -e "$STAMP" ]; then echo '{}'; exit 0; fi

if [ "$KIND" = "DONE" ]; then TYPE="report_completed"; else TYPE="error_report"; fi
"$ROOT/scripts/inbox_write.sh" "$SINK" "$AGENT_ID reports $KIND on $TASK_ID" "$TYPE" "$AGENT_ID" >/dev/null
: > "$STAMP"

echo '{}'
