#!/usr/bin/env bash
# Mitigation parity tests (PRD §10.8 / §13). Each reproduces the failure the
# reference mitigation prevents and asserts the new system survives it.
# Implemented now: M3, M4, M7, M8, M9, M10. Pending the watcher daemon: M1,M2,M5,M6,M11.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"
cd "$ROOT"
# shellcheck source=../lib/cli_adapter.sh
. lib/cli_adapter.sh
# shellcheck source=../lib/escalation.sh
. lib/escalation.sh

fail=0
ok()   { printf '  ok: %s\n' "$1"; }
bad()  { printf '  FAIL: %s\n' "$1" >&2; fail=1; }
eq()   { if [ "$1" = "$2" ]; then ok "$3"; else printf '  FAIL: %s (got %q want %q)\n' "$3" "$1" "$2" >&2; fail=1; fi; }

msg_types() { "$PY" - "$1" <<'PYEOF'
import sys, yaml
with open(sys.argv[1]) as f: d = yaml.safe_load(f) or {}
print(" ".join(m.get("type","") for m in (d.get("messages") or [])))
PYEOF
}
yaml_field() { "$PY" - "$1" "$2" <<'PYEOF'
import sys, yaml
with open(sys.argv[1]) as f: d = yaml.safe_load(f) or {}
print(d.get(sys.argv[2], ""))
PYEOF
}

echo "== M3: Codex never accepts Ctrl-C when idle (claude does) =="
cli_tolerates_ctrlc claude; eq "$?" "0" "claude tolerates Ctrl-C"
cli_tolerates_ctrlc codex;  eq "$?" "1" "codex refuses Ctrl-C"

echo "== M7: unknown CLI fails CLOSED to codex-safe =="
eq "$(cli_reset_cmd whatever)" "/new" "unknown CLI reset = /new (not /clear)"
cli_tolerates_ctrlc whatever; eq "$?" "1" "unknown CLI refuses Ctrl-C"

echo "== M10: escalation has three phases =="
eq "$(escalation_phase 10)"  "nudge"  "age 10s  -> nudge"
eq "$(escalation_phase 150)" "escape" "age 150s -> escape"
eq "$(escalation_phase 300)" "clear"  "age 300s -> clear"

echo "== M8: /clear respects a cooldown =="
should_send_clear 0 1000;    eq "$?" "0" "never-cleared -> allowed"
should_send_clear 900 1000;  eq "$?" "1" "100s ago (<300 cooldown) -> blocked"
should_send_clear 600 1000;  eq "$?" "0" "400s ago (>=300) -> allowed"

echo "== M4: redo uses a versioned id + redo_of + clear_command (never task_assigned) =="
bash scripts/init_queue.sh >/dev/null
bash scripts/redo_task.sh staff2 subtask_x subtask_x_r2 >/dev/null
eq "$(yaml_field queue/tasks/staff2.yaml task_id)" "subtask_x_r2" "new versioned task_id"
eq "$(yaml_field queue/tasks/staff2.yaml redo_of)" "subtask_x"     "redo_of preserved"
eq "$(yaml_field queue/tasks/staff2.yaml status)"  "assigned"      "status=assigned"
TYPES="$(msg_types queue/inbox/staff2.yaml)"
case "$TYPES" in *clear_command*) ok "redo sent clear_command" ;; *) bad "redo did not send clear_command (got: $TYPES)" ;; esac
case "$TYPES" in *task_assigned*) bad "redo wrongly sent task_assigned" ;; *) ok "redo did NOT send task_assigned" ;; esac

echo "== M9: concurrent writes to one inbox don't corrupt (RACE-001) =="
bash scripts/init_queue.sh >/dev/null
( bash scripts/inbox_write.sh advisor "A" cmd_new ceo >/dev/null ) &
( bash scripts/inbox_write.sh advisor "B" cmd_new manager >/dev/null ) &
( bash scripts/inbox_write.sh advisor "C" cmd_new staff1 >/dev/null ) &
wait
COUNT="$("$PY" - <<'PYEOF'
import yaml
with open("queue/inbox/advisor.yaml") as f: d = yaml.safe_load(f) or {}
print(len(d.get("messages") or []))
PYEOF
)"
eq "$COUNT" "3" "all 3 concurrent messages present, file valid YAML"

echo "== pending (need the watcher daemon) =="
for m in "M1 idle-flag persists through nudge" "M2 inotify rc=1 = event" \
         "M5 stop-hook loop-break" "M6 auto-recovery dedup" "M11 loop-timeout + WSL symlink"; do
  printf '  PENDING: %s\n' "$m"
done

if [ "$fail" -eq 0 ]; then echo "== parity (implemented subset) OK =="; else echo "== parity FAILED =="; fi
exit "$fail"
