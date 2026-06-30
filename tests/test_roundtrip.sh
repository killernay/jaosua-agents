#!/usr/bin/env bash
# Walking-skeleton round-trip proof (PRD Phase 1, revised for CLI-agnostic completion).
# Mock-based: no real CLI/tmux. Proves the architecture end-to-end:
#   ceo assigns -> worker writes report `status: done` -> the CLI-AGNOSTIC completion
#   authority (notify_completion.py) notifies the report-sink (manager), deduped.
# Keystone negatives: a report still in_progress does NOT notify (no false trigger),
# and completion reads a STRUCTURED field — never prose (the C1 fix).
# Codex coverage: the SAME path is driven for a codex worker (no Stop hook involved).
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"
cd "$ROOT"

fail=0
note() { printf '%s\n' "$*"; }
check() { if [ "$1" = "$2" ]; then note "  ok: $3"; else printf '  FAIL: %s (got %q want %q)\n' "$3" "$1" "$2" >&2; fail=1; fi; }
count_type() { "$PY" - "$1" "$2" <<'PYEOF'
import sys, yaml
with open(sys.argv[1]) as f: data = yaml.safe_load(f) or {}
print(sum(1 for m in (data.get("messages") or []) if m.get("type") == sys.argv[2]))
PYEOF
}
# drive one worker: assign a task, write its report at <status>, run completion authority
assign() { bash scripts/inbox_write.sh "$1" "do work" task_assigned "$2" >/dev/null
  "$PY" scripts/queue_write.py task "$1" "task_id=$3" parent_cmd=cmd_demo status=assigned >/dev/null; }
report_status() { "$PY" scripts/queue_write.py report "$1" "task_id=$2" "status=$3" >/dev/null; }

note "== init =="
bash scripts/init_queue.sh >/dev/null
SINK="$("$PY" scripts/registry.py report-sink)"
check "$SINK" "manager" "report-sink resolves to manager (capability flag, not name-match)"
SINK_INBOX="queue/inbox/$SINK.yaml"

note "== ceo assigns subtask_demo1 to staff1 (claude worker) =="
assign staff1 ceo subtask_demo1
check "$(count_type queue/inbox/staff1.yaml task_assigned)" "1" "staff1 received task_assigned"

note "== negative: report still in_progress must NOT notify =="
report_status staff1 subtask_demo1 in_progress
"$PY" scripts/notify_completion.py staff1 2>/dev/null
check "$(count_type "$SINK_INBOX" report_completed)" "0" "in_progress did NOT notify (no false trigger)"

note "== staff1 finishes: report status=done -> CLI-agnostic authority notifies sink =="
report_status staff1 subtask_demo1 done
"$PY" scripts/notify_completion.py staff1 2>/dev/null
check "$(count_type "$SINK_INBOX" report_completed)" "1" "structured status:done -> manager got report_completed"

note "== dedupe: running the authority again must NOT double-notify =="
"$PY" scripts/notify_completion.py staff1 2>/dev/null
check "$(count_type "$SINK_INBOX" report_completed)" "1" "no duplicate notification"

note "== CODEX coverage: a codex worker completes via the SAME path (no Stop hook) =="
# staff6 is codex per config/agents.yaml; drive it identically
assign staff6 manager subtask_codex1
report_status staff6 subtask_codex1 done
"$PY" scripts/notify_completion.py staff6 2>/dev/null
check "$(count_type "$SINK_INBOX" report_completed)" "2" "codex worker also notified the sink (CLI-agnostic)"

note "== failure path: status=failed -> error_report =="
assign staff2 manager subtask_fail1
report_status staff2 subtask_fail1 failed
"$PY" scripts/notify_completion.py staff2 2>/dev/null
check "$(count_type "$SINK_INBOX" error_report)" "1" "status:failed -> manager got error_report"

note "== the claude Stop hook is just an accelerator for the same authority =="
bash scripts/init_queue.sh >/dev/null
assign staff1 ceo subtask_hook1
report_status staff1 subtask_hook1 done
printf '{"stop_hook_active": false}' | JAOSUA_HOOK_AGENT_ID=staff1 bash scripts/stop_hook.sh >/dev/null
check "$(count_type "$SINK_INBOX" report_completed)" "1" "Stop hook drove the same notify (claude fast path)"

note "== self-send guard =="
if bash scripts/inbox_write.sh ceo "x" cmd_new ceo >/dev/null 2>&1; then
  printf '  FAIL: self-send was allowed\n' >&2; fail=1
else
  note "  ok: self-send rejected"
fi

if [ "$fail" -eq 0 ]; then note "== round-trip OK =="; else note "== round-trip FAILED =="; fi
exit "$fail"
