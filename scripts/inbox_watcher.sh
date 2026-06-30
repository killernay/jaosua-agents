#!/usr/bin/env bash
# inbox_watcher.sh <agent_id> <pane> <cli>
# Per-agent delivery daemon (PRD §6.1). Watches the agent's inbox and wakes the
# pane via tmux send-keys, with the escalation ladder and the hard-won mitigations.
#
# NOTE: intentionally NOT `set -e` — a send path must never abort the daemon
# (reference lesson; `send_wakeup` never returns non-zero). The tmux layer is
# mockable (JAOSUA_TMUX_MOCK=<dir>) so the parity tests run deterministically with
# no real tmux. Setting __WATCHER_TESTING__ loads the functions without the loop.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"
# shellcheck source=../lib/compat.sh
. "$ROOT/lib/compat.sh"
# shellcheck source=../lib/cli_adapter.sh
. "$ROOT/lib/cli_adapter.sh"
# shellcheck source=../lib/escalation.sh
. "$ROOT/lib/escalation.sh"

INOTIFY_TIMEOUT="${INOTIFY_TIMEOUT:-30}"   # loop timeout — WSL2 /mnt/c gap safety (M11)
IDLE_DIR="$ROOT/queue/.idle"
STATE_DIR="$ROOT/queue/.state"

# --- mockable tmux layer ---
wt_send_keys() {  # <pane> <key> [key...]
  if [ -n "${JAOSUA_TMUX_MOCK:-}" ]; then
    shift; printf '%s\n' "$*" >> "$JAOSUA_TMUX_MOCK/sent.log"
  else
    tmux send-keys -t "$1" "${@:2}" 2>/dev/null || true
  fi
}
wt_capture() {  # <pane>
  if [ -n "${JAOSUA_TMUX_MOCK:-}" ]; then
    cat "$JAOSUA_TMUX_MOCK/pane.txt" 2>/dev/null || true
  else
    tmux capture-pane -t "$1" -p 2>/dev/null || true
  fi
}
# wt_pane_alive <pane> -> rc 0 if the pane still exists. Uses list-panes, NOT
# display-message: `display-message -t <dead-pane> -p` falls back to a live client
# and returns 0, so it cannot detect a vanished pane. In mock mode, the presence of
# $JAOSUA_TMUX_MOCK/dead marks the pane as gone.
wt_pane_alive() {  # <pane>
  if [ -n "${JAOSUA_TMUX_MOCK:-}" ]; then
    [ -e "$JAOSUA_TMUX_MOCK/dead" ] && return 1 || return 0
  else
    tmux list-panes -t "$1" >/dev/null 2>&1
  fi
}

# --- M2: map the watch backend's return code to an action ---
# inotify reports rc=1 when an atomic tmp+rename replaces the inode (DELETE_SELF);
# the file still exists with new content, so rc=1 is an EVENT, not an error.
watch_event_action() {  # <rc> -> process|timeout
  case "$1" in
    2)   printf 'timeout\n' ;;
    0|1) printf 'process\n' ;;
    *)   printf 'process\n' ;;
  esac
}

# --- M11: inbox storage — Linux puts the inbox on a Linux FS (symlink) to dodge the
# /mnt/c inotify gap; Darwin uses a plain dir (fswatch handles native paths). ---
inbox_storage_kind() {
  if [ "$(uname -s)" = "Darwin" ]; then printf 'plain\n'; else printf 'symlink\n'; fi
}

unread_count() {  # <inbox_path>
  "$PY" - "$1" <<'PYEOF'
import sys, yaml
try:
    with open(sys.argv[1]) as f: d = yaml.safe_load(f) or {}
except FileNotFoundError:
    print(0); raise SystemExit
print(sum(1 for m in (d.get("messages") or []) if not m.get("read")))
PYEOF
}

# --- M1: the nudge MUST leave the idle flag in place. Removing it causes a
# false-busy state that permanently suppresses future nudges (deadlock). ---
nudge_agent() {  # <agent> <pane> <cli> <count>
  local cli="$3" pane="$2" n="$4"
  # (idle flag deliberately untouched here)
  if cli_needs_suggest_dismiss "$cli"; then
    wt_send_keys "$pane" "x"; wt_send_keys "$pane" "C-u"
  fi
  wt_send_keys "$pane" "inbox${n}"
  wt_send_keys "$pane" "Enter"
  return 0   # never non-zero (set -e protection upstream)
}

# Escape recovery (phase 2). Codex never receives Ctrl-C (M3); for it we send only Escape.
escalate_escape() {  # <agent> <pane> <cli> <count>
  local cli="$3" pane="$2"
  wt_send_keys "$pane" "Escape"
  if cli_tolerates_ctrlc "$cli"; then wt_send_keys "$pane" "C-c"; fi
  nudge_agent "$1" "$pane" "$cli" "$4"
  return 0
}

# --- M6: auto-recovery enqueue is deduped — at most one pending [auto-recovery]. ---
has_pending_recovery() {  # <inbox> -> rc 0 if a pending [auto-recovery] exists
  "$PY" - "$1" <<'PYEOF'
import sys, yaml
try:
    with open(sys.argv[1]) as f: d = yaml.safe_load(f) or {}
except FileNotFoundError:
    raise SystemExit(1)
for m in (d.get("messages") or []):
    if not m.get("read") and str(m.get("content","")).startswith("[auto-recovery]"):
        raise SystemExit(0)
raise SystemExit(1)
PYEOF
}
enqueue_recovery() {  # <agent>
  local agent="$1" inbox="$ROOT/queue/inbox/$1.yaml"
  if has_pending_recovery "$inbox"; then return 0; fi   # dedup
  "$ROOT/scripts/inbox_write.sh" "$agent" \
    "[auto-recovery] context was reset; re-read your task YAML and resume." \
    task_assigned manager >/dev/null 2>&1 || true
  return 0
}

# --- main loop (skipped under __WATCHER_TESTING__) ---
_watch_once() {  # <inbox> -> rc from the backend
  if command -v fswatch >/dev/null 2>&1; then
    gtimeout "$INOTIFY_TIMEOUT" fswatch -1 --event Updated --event Renamed "$1" >/dev/null 2>&1
    local rc=$?; [ "$rc" = "124" ] && return 2; return "$rc"
  elif command -v inotifywait >/dev/null 2>&1; then
    inotifywait -q -t "$INOTIFY_TIMEOUT" -e modify -e close_write "$1" >/dev/null 2>&1
    local rc=$?; [ "$rc" = "2" ] && return 2; return "$rc"
  else
    sleep 2; return 0
  fi
}

main() {
  local agent="$1" pane="$2" cli="$3"
  local inbox="$ROOT/queue/inbox/$agent.yaml"
  mkdir -p "$IDLE_DIR" "$STATE_DIR"
  while true; do
    _watch_once "$inbox"; local action; action="$(watch_event_action $?)"
    # self-terminate if our pane vanished (agent/session ended) — don't spin forever
    if ! wt_pane_alive "$pane"; then exit 0; fi
    # CLI-agnostic completion backstop: notify the sink if this agent's report YAML
    # reached done/failed (covers codex, which has no Stop hook). Deduped internally.
    "$PY" "$ROOT/scripts/notify_completion.py" "$agent" >/dev/null 2>&1 || true
    [ "$action" = "timeout" ] && continue
    sleep 0.3
    local n; n="$(unread_count "$inbox")"
    [ "$n" -gt 0 ] && nudge_agent "$agent" "$pane" "$cli" "$n"
  done
}

if [ -z "${__WATCHER_TESTING__:-}" ]; then
  [ "$#" -ge 3 ] || { echo "usage: inbox_watcher.sh <agent_id> <pane> <cli>" >&2; exit 1; }
  main "$1" "$2" "$3"
fi
