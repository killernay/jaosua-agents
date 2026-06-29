#!/usr/bin/env bash
# redo_task.sh <agent> <orig_task_id> <new_task_id> [instruction]
# The redo protocol (mitigation M4). A task that came back done/failed but must be
# redone is NOT re-sent as task_assigned (the agent still thinks it is done and would
# wake with stale context). Instead: write a NEW versioned task_id carrying redo_of,
# then send a `clear_command` so the agent's context is wiped and it re-reads fresh.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"

AGENT="${1:?agent}"; ORIG="${2:?orig_task_id}"; NEW="${3:?new_task_id}"
INSTR="${4:-Redo of $ORIG. Context was reset; re-read your task YAML ($NEW) and start fresh.}"

"$PY" - "$ROOT/queue/tasks/$AGENT.yaml" "$NEW" "$ORIG" <<'PYEOF'
import sys, yaml
path, new_id, orig = sys.argv[1:4]
try:
    with open(path) as f: t = yaml.safe_load(f) or {}
except FileNotFoundError:
    t = {}
t.update({"task_id": new_id, "redo_of": orig, "status": "assigned"})
t.setdefault("parent_cmd", t.get("parent_cmd"))
t.setdefault("timestamp", "")
with open(path, "w") as f: yaml.safe_dump(t, f, sort_keys=False, allow_unicode=True)
PYEOF

# clear_command — NOT task_assigned. This is the M4 invariant.
"$ROOT/scripts/inbox_write.sh" "$AGENT" "$INSTR" clear_command manager >/dev/null
echo "redo: $AGENT $ORIG -> $NEW (clear_command sent)"
