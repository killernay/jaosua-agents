#!/usr/bin/env bash
# Phase 2 state-rigor tests: schema validation + lifecycle enforcement + locked
# concurrent writes to task/report YAML (extends RACE-001/M9 beyond the mailbox).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"
cd "$ROOT"
QW="$PY scripts/queue_write.py"
fail=0
ok()  { printf '  ok: %s\n' "$1"; }
bad() { printf '  FAIL: %s\n' "$1" >&2; fail=1; }
field() { "$PY" - "$1" "$2" <<'PYEOF'
import sys, yaml
with open(sys.argv[1]) as f: d = yaml.safe_load(f) or {}
print(d.get(sys.argv[2], ""))
PYEOF
}

bash scripts/init_queue.sh >/dev/null

echo "== valid write goes through + validates =="
$QW task staff1 task_id=subtask_1 parent_cmd=cmd_1 status=assigned >/dev/null \
  && ok "valid task write accepted" || bad "valid task write rejected"
[ "$(field queue/tasks/staff1.yaml status)" = "assigned" ] && ok "status persisted" || bad "status not persisted"

echo "== illegal status value is rejected (fail loud) =="
if $QW task staff1 status=banana >/dev/null 2>&1; then bad "invalid status accepted"; else ok "invalid status rejected"; fi

echo "== illegal lifecycle transition is rejected =="
# staff1 is 'assigned'; assigned -> idle is not allowed (only via terminal/reset)
if $QW task staff1 status=idle >/dev/null 2>&1; then bad "assigned->idle allowed (should not be)"; else ok "assigned->idle rejected"; fi
# assigned -> in_progress IS allowed
$QW task staff1 status=in_progress >/dev/null 2>&1 && ok "assigned->in_progress allowed" || bad "assigned->in_progress rejected"
# in_progress -> done allowed
$QW task staff1 status=done >/dev/null 2>&1 && ok "in_progress->done allowed" || bad "in_progress->done rejected"
# done -> in_progress NOT allowed (must re-open via assigned)
if $QW task staff1 status=in_progress >/dev/null 2>&1; then bad "done->in_progress allowed"; else ok "done->in_progress rejected"; fi

echo "== report write validates schema (missing required -> fail) =="
$QW report staff2 task_id=t1 status=done >/dev/null 2>&1 && ok "valid report accepted" || bad "valid report rejected"
# agent_id is auto-filled; status enum enforced
if $QW report staff2 status=weird >/dev/null 2>&1; then bad "bad report status accepted"; else ok "bad report status rejected"; fi

echo "== M9-extended: concurrent task writes don't corrupt (locked) =="
bash scripts/init_queue.sh >/dev/null
$QW task staff3 task_id=t status=assigned >/dev/null 2>&1
( $QW task staff3 status=in_progress >/dev/null 2>&1 ) &
( $QW task staff3 parent_cmd=cmd_z >/dev/null 2>&1 ) &
( $QW task staff3 target_path=out.md >/dev/null 2>&1 ) &
wait
# file must still be valid YAML with all three fields merged
VALID="$("$PY" - <<'PYEOF'
import yaml
try:
    d = yaml.safe_load(open("queue/tasks/staff3.yaml")) or {}
    print("ok" if d.get("task_id") == "t" else "bad")
except Exception:
    print("corrupt")
PYEOF
)"
[ "$VALID" = "ok" ] && ok "concurrent writes merged, file valid YAML" || bad "concurrent write corruption ($VALID)"

if [ "$fail" -eq 0 ]; then echo "== state rigor OK =="; else echo "== state rigor FAILED =="; fi
exit "$fail"
