#!/usr/bin/env bash
# init_queue.sh — (re)create the runtime queue with idle stubs for every agent.
# queue/ is runtime state (gitignored). Stubs are schema-valid.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"

# .notified/.idle/.state hold runtime stamps — cleared on a fresh init.
rm -rf "$ROOT/queue/.notified" "$ROOT/queue/.state"
mkdir -p "$ROOT/queue/inbox" "$ROOT/queue/tasks" "$ROOT/queue/reports" \
         "$ROOT/queue/.notified" "$ROOT/queue/.idle" "$ROOT/queue/.state"

for id in $("$PY" "$ROOT/scripts/registry.py" agents); do
  printf 'messages: []\n' > "$ROOT/queue/inbox/$id.yaml"
  printf 'task_id: null\nparent_cmd: null\nstatus: idle\ntimestamp: ""\n' > "$ROOT/queue/tasks/$id.yaml"
  printf 'agent_id: %s\ntask_id: null\nstatus: idle\ntimestamp: ""\n' "$id" > "$ROOT/queue/reports/${id}_report.yaml"
done
echo "queue initialized for: $("$PY" "$ROOT/scripts/registry.py" agents | tr '\n' ' ')"
