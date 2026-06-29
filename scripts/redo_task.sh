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

# schema-validated, locked write via the single safe path (Phase 2). A terminal
# task (done/failed/cancelled) -> assigned is a legal re-open transition.
"$PY" "$ROOT/scripts/queue_write.py" task "$AGENT" \
  "task_id=$NEW" "redo_of=$ORIG" "status=assigned" >/dev/null

# clear_command — NOT task_assigned. This is the M4 invariant.
"$ROOT/scripts/inbox_write.sh" "$AGENT" "$INSTR" clear_command manager >/dev/null
echo "redo: $AGENT $ORIG -> $NEW (clear_command sent)"
