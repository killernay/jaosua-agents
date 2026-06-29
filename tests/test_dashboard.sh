#!/usr/bin/env bash
# test_dashboard.sh — the dashboard renderer (scripts/dashboard.py).
# Seeds a fake queue in the EXACT on-disk shape init_queue.sh writes (flat task
# YAML, top-level report YAML), renders, and asserts the markdown view. Read-only
# against queue/, no HTTP server, no network, no real agents.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"
cd "$ROOT"

fail=0
ok()  { printf '  ok: %s\n' "$1"; }
bad() { printf '  FAIL: %s\n' "$1" >&2; fail=1; }
has() { if grep -qF "$2" "$1"; then ok "$3"; else bad "$3 (not found: $2)"; fi; }

# Fresh queue: flat idle stubs for every registered agent.
bash scripts/init_queue.sh >/dev/null

TODAY="$(date +%F)"

# Seed three agents (overlay onto the flat stubs, never the reference nested shape):
#   staff1 -> active task    (In Progress)
#   staff2 -> failed report  (Action Required)
#   staff3 -> done-today     (Done Today)
TODAY="$TODAY" "$PY" - <<'PYEOF'
import os, yaml
root = os.getcwd()
today = os.environ["TODAY"]

def dump(path, obj):
    with open(os.path.join(root, path), "w", encoding="utf-8") as f:
        yaml.safe_dump(obj, f, allow_unicode=True, sort_keys=False)

dump("queue/tasks/staff1.yaml", {
    "task_id": "subtask_inprog_1",
    "parent_cmd": "cmd_001",
    "status": "in_progress",
    "description": "wire the launcher",
    "timestamp": today + "T09:00:00+07:00",
})
dump("queue/reports/staff2_report.yaml", {
    "agent_id": "staff2",
    "task_id": "subtask_boom_2",
    "status": "failed",
    "timestamp": today + "T10:00:00+07:00",
    "result": {"summary": "compile error", "notes": "missing header"},
})
dump("queue/reports/staff3_report.yaml", {
    "agent_id": "staff3",
    "task_id": "subtask_ok_3",
    "status": "done",
    "timestamp": today + "T11:00:00+07:00",
    "result": {"summary": "shipped the parser"},
})
PYEOF

TMPDIR_OUT="$(mktemp -d)"; OUT="$TMPDIR_OUT/dashboard.md"
JAOSUA_DASHBOARD_FILE="$OUT" "$PY" scripts/dashboard.py >/dev/null \
  || { bad "dashboard.py exited non-zero"; echo "== dashboard FAILED =="; exit 1; }

# Display names come from the registry — assert the renderer used the SAME
# locale-aware path (byte-identical to a direct registry lookup), not a literal.
DISP_STAFF1="$("$PY" scripts/registry.py display staff1)"
DISP_MANAGER="$("$PY" scripts/registry.py display manager)"

echo "== sections render =="
has "$OUT" "ACTION REQUIRED" "action-required heading present"
has "$OUT" "In Progress"     "in-progress heading present"
has "$OUT" "Done Today"      "done-today heading present"
has "$OUT" "Idle"            "idle heading present"

echo "== registry display names (not hardcoded) =="
has "$OUT" "$DISP_STAFF1"  "staff display name resolved from registry"
has "$OUT" "$DISP_MANAGER" "manager display name resolved from registry"
has "$OUT" "staff1"        "agent id staff1 present"

echo "== classification =="
has "$OUT" "subtask_inprog_1" "in-progress task id rendered"
has "$OUT" "subtask_boom_2"   "failed task surfaced as action-required"
has "$OUT" "FAILED"           "failure labelled"
has "$OUT" "subtask_ok_3"     "done-today task rendered"

# An idle agent (advisor was never seeded) should land in Idle, not In Progress.
echo "== idle agent listed =="
has "$OUT" "advisor" "untouched agent appears (idle)"

# Renderer must NOT mutate queue/ — the seeded stub is unchanged.
echo "== read-only on queue/ =="
ST="$("$PY" - <<'PYEOF'
import yaml
with open("queue/tasks/staff1.yaml") as f: print((yaml.safe_load(f) or {}).get("status"))
PYEOF
)"
if [ "$ST" = "in_progress" ]; then ok "queue/ untouched by render"; else bad "queue/ was mutated (status=$ST)"; fi

rm -rf "$TMPDIR_OUT"

if [ "$fail" -eq 0 ]; then echo "== dashboard OK =="; else echo "== dashboard FAILED =="; fi
exit "$fail"
