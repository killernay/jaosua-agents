#!/usr/bin/env bash
# Walking-skeleton round-trip proof (PRD Phase 1). Mock-based: no real CLI/tmux.
# Proves the architecture end-to-end:
#   ceo assigns -> staff1 "acts" -> emits <<DONE:task_id>> -> stop hook detects the
#   STRUCTURED sentinel -> notifies the report-sink (manager), deduped.
# And the keystone negative: human PROSE ("task completed"/"เสร็จแล้ว") does NOT trigger.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"
cd "$ROOT"

fail=0
note() { printf '%s\n' "$*"; }
check() { if [ "$1" = "$2" ]; then note "  ok: $3"; else printf '  FAIL: %s (got %q want %q)\n' "$3" "$1" "$2" >&2; fail=1; fi; }

# count messages of a given type in an inbox
count_type() { "$PY" - "$1" "$2" <<'PYEOF'
import sys, yaml
inbox, mtype = sys.argv[1], sys.argv[2]
with open(inbox) as f: data = yaml.safe_load(f) or {}
print(sum(1 for m in (data.get("messages") or []) if m.get("type") == mtype))
PYEOF
}

note "== init =="
bash scripts/init_queue.sh >/dev/null
SINK="$("$PY" scripts/registry.py report-sink)"
check "$SINK" "manager" "report-sink resolves to manager (capability flag, not name-match)"
SINK_INBOX="queue/inbox/$SINK.yaml"

note "== ceo assigns subtask_demo1 to staff1 =="
bash scripts/inbox_write.sh staff1 "Write hello.md" task_assigned ceo >/dev/null
"$PY" - <<'PYEOF'
import yaml
with open("queue/tasks/staff1.yaml") as f: t = yaml.safe_load(f)
t.update({"task_id":"subtask_demo1","parent_cmd":"cmd_demo","status":"assigned","timestamp":"2026-06-29T20:00:00+0700"})
with open("queue/tasks/staff1.yaml","w") as f: yaml.safe_dump(t,f,sort_keys=False)
PYEOF
check "$(count_type "queue/inbox/staff1.yaml" task_assigned)" "1" "staff1 received task_assigned"

note "== staff1 acts: writes report (status=done) and emits the sentinel =="
"$PY" - <<'PYEOF'
import yaml
r = {"agent_id":"staff1","task_id":"subtask_demo1","parent_cmd":"cmd_demo",
     "status":"done","timestamp":"2026-06-29T20:05:00+0700",
     "result":{"summary":"hello.md written","files_modified":["hello.md"]}}
with open("queue/reports/staff1_report.yaml","w") as f: yaml.safe_dump(r,f,sort_keys=False)
PYEOF
LAST_MSG='Finished writing hello.md as requested. <<DONE:subtask_demo1>>'
printf '{"last_assistant_message": %s}' "$("$PY" -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$LAST_MSG")" \
  | JAOSUA_HOOK_AGENT_ID=staff1 bash scripts/stop_hook.sh >/dev/null

check "$(count_type "$SINK_INBOX" report_completed)" "1" "sentinel -> manager got report_completed"

note "== dedupe: same sentinel again must NOT double-notify =="
printf '{"last_assistant_message": %s}' "$("$PY" -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$LAST_MSG")" \
  | JAOSUA_HOOK_AGENT_ID=staff1 bash scripts/stop_hook.sh >/dev/null
check "$(count_type "$SINK_INBOX" report_completed)" "1" "no duplicate notification"

note "== KEYSTONE: human prose must NOT trigger (the C1 fix) =="
PROSE='งานเสร็จเรียบร้อยแล้วครับ — task completed, report updated.'
printf '{"last_assistant_message": %s}' "$("$PY" -c 'import json,sys;print(json.dumps(sys.argv[1]))' "$PROSE")" \
  | JAOSUA_HOOK_AGENT_ID=staff1 bash scripts/stop_hook.sh >/dev/null
check "$(count_type "$SINK_INBOX" report_completed)" "1" "prose ('task completed'/'เสร็จแล้ว') did NOT notify"

note "== self-send guard =="
if bash scripts/inbox_write.sh ceo "x" cmd_new ceo >/dev/null 2>&1; then
  printf '  FAIL: self-send was allowed\n' >&2; fail=1
else
  note "  ok: self-send rejected"
fi

if [ "$fail" -eq 0 ]; then note "== round-trip OK =="; else note "== round-trip FAILED =="; fi
exit "$fail"
