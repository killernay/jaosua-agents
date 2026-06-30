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
__WATCHER_TESTING__=1
# shellcheck source=../scripts/inbox_watcher.sh
. scripts/inbox_watcher.sh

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
count_type() { "$PY" - "$1" "$2" <<'PYEOF'
import sys, yaml
with open(sys.argv[1]) as f: d = yaml.safe_load(f) or {}
print(sum(1 for m in (d.get("messages") or []) if m.get("type") == sys.argv[2]))
PYEOF
}
count_prefix() { "$PY" - "$1" "$2" <<'PYEOF'
import sys, yaml
with open(sys.argv[1]) as f: d = yaml.safe_load(f) or {}
print(sum(1 for m in (d.get("messages") or []) if str(m.get("content","")).startswith(sys.argv[2])))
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

echo "== M1: the nudge must NOT remove the idle flag (else false-busy deadlock) =="
bash scripts/init_queue.sh >/dev/null
MOCK="$(mktemp -d)"; : > "$MOCK/sent.log"
touch queue/.idle/staff1
export JAOSUA_TMUX_MOCK="$MOCK"
nudge_agent staff1 "fake:pane" claude 2
unset JAOSUA_TMUX_MOCK
if [ -e queue/.idle/staff1 ]; then ok "idle flag survived the nudge"; else bad "nudge removed the idle flag"; fi
if grep -q 'inbox2' "$MOCK/sent.log"; then ok "nudge 'inbox2' was sent"; else bad "nudge not sent"; fi
rm -rf "$MOCK"

echo "== M2: inotify rc=1 (atomic-rename inode swap) is an EVENT, not an error =="
eq "$(watch_event_action 0)" "process" "rc 0 -> process"
eq "$(watch_event_action 1)" "process" "rc 1 (inode replaced) -> process (not dropped)"
eq "$(watch_event_action 2)" "timeout" "rc 2 -> timeout"

echo "== M5: stop-hook loop-break (re-entry must exit 0 without re-processing) =="
bash scripts/init_queue.sh >/dev/null
printf '{"stop_hook_active": true, "last_assistant_message": "all done <<DONE:t1>>"}' \
  | JAOSUA_HOOK_AGENT_ID=staff1 bash scripts/stop_hook.sh >/dev/null
eq "$?" "0" "loop-break exits 0"
eq "$(count_type queue/inbox/manager.yaml report_completed)" "0" "re-entry did NOT re-notify"

echo "== M6: auto-recovery enqueue is deduped (at most one pending) =="
bash scripts/init_queue.sh >/dev/null
enqueue_recovery staff3
enqueue_recovery staff3
eq "$(count_prefix queue/inbox/staff3.yaml '[auto-recovery]')" "1" "second enqueue deduped"

echo "== M11: loop timeout + platform inbox storage =="
eq "$INOTIFY_TIMEOUT" "30" "loop timeout = 30s (WSL2 /mnt/c gap safety)"
eq "$(inbox_storage_kind)" "plain" "Darwin uses a plain inbox dir (Linux would symlink)"

echo "== M12: watcher detects a vanished pane (list-panes, not display-message) =="
MOCK="$(mktemp -d)"
export JAOSUA_TMUX_MOCK="$MOCK"
wt_pane_alive "fake:pane"; eq "$?" "0" "live pane -> alive"
touch "$MOCK/dead"
wt_pane_alive "fake:pane"; eq "$?" "1" "vanished pane -> dead (would trigger self-exit)"
unset JAOSUA_TMUX_MOCK
rm -rf "$MOCK"

echo "== M13: the daemon's per-cycle decision IS the tested function (wires the mitigations) =="
# watcher_decide <human> <command_layer> <busy> <n_unread> <age>
eq "$(watcher_decide 0 0 0 0 999)"  "idle"       "no unread -> idle"
eq "$(watcher_decide 1 0 0 3 999)"  "skip-human" "human-facing pane never nudged (protected)"
eq "$(watcher_decide 0 0 1 3 999)"  "skip-busy"  "busy agent -> defer (優先度2)"
eq "$(watcher_decide 0 0 0 3 10)"   "nudge"      "fresh unread -> nudge (phase 1, via escalation_phase)"
eq "$(watcher_decide 0 0 0 3 150)"  "escape"     "ignored 2-4min -> escape (phase 2)"
eq "$(watcher_decide 0 0 0 3 300)"  "clear"      "ignored 4min+ -> clear (phase 3)"
eq "$(watcher_decide 0 1 0 3 300)"  "escape"     "command-layer exempt from /clear -> escape instead"

echo "== M13b: busy detection reads the pane (mockable, C2 quarantined) =="
MOCK="$(mktemp -d)"; export JAOSUA_TMUX_MOCK="$MOCK"
printf 'Working… (12s · ↑ 451 tokens)\n' > "$MOCK/pane.txt"
wt_agent_busy "fake:pane" claude; eq "$?" "0" "pane shows 'Working…' -> busy"
printf '❯ \n' > "$MOCK/pane.txt"
wt_agent_busy "fake:pane" claude; eq "$?" "1" "pane at prompt -> idle"
unset JAOSUA_TMUX_MOCK; rm -rf "$MOCK"

if [ "$fail" -eq 0 ]; then echo "== parity M1-M11 OK =="; else echo "== parity FAILED =="; fi
exit "$fail"
