#!/usr/bin/env bash
# start.sh [--go]   launch the jaosua-agents formation.
#
# Default is DRY-RUN: it prints the exact plan (sessions, panes, @agent_id stamps,
# launch commands, watcher spawns) and touches nothing — safe to run anywhere.
# `--go` executes for real: creates the tmux sessions, stamps each pane, launches
# the CLI per agent, and spawns a watcher per agent.
#
# WARNING: `--go` starts real (paid) CLI agents and creates tmux sessions named
# `<orchestrator>` and `<workers>` (from theme.yaml). It never touches other sessions.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"
# shellcheck source=../lib/cli_adapter.sh
. "$ROOT/lib/cli_adapter.sh"
reg() { "$PY" "$ROOT/scripts/registry.py" "$@"; }

MODE=dry
[ "${1:-}" = "--go" ] && MODE=go

ORCH="$(reg session orchestrator)"   # e.g. ceo
WORK="$(reg session workers)"        # e.g. office

plan() { printf '%s\n' "$*"; }
run()  { if [ "$MODE" = go ]; then eval "$@"; else plan "WOULD: $*"; fi; }

if [ "$MODE" = go ]; then
  bash "$ROOT/scripts/init_queue.sh" >/dev/null
  # Pre-accept the Claude trust dialog so agents land at the prompt, not the trust screen.
  "$PY" "$ROOT/scripts/pretrust.py" "$ROOT" || true
fi

plan "== jaosua-agents launch plan (mode=$MODE) =="
plan "SESSION orchestrator=$ORCH workers=$WORK"

# Build the office grid (one pane per non-ceo agent) when going live.
if [ "$MODE" = go ]; then
  tmux has-session -t "$ORCH" 2>/dev/null || tmux new-session -d -s "$ORCH" -n main
  tmux has-session -t "$WORK" 2>/dev/null || tmux new-session -d -s "$WORK" -n agents
fi

# dismiss the codex "Update available?" first-run prompt if (and only if) it is on
# screen — it fully blocks the agent otherwise. Always picks Skip; never auto-updates.
dismiss_codex_update() {  # <pane>
  local txt; txt="$(tmux capture-pane -t "$1" -p 2>/dev/null || true)"
  if printf '%s' "$txt" | grep -qiE 'Update available|1\. *Update now'; then
    tmux send-keys -t "$1" "2"; sleep 0.3; tmux send-keys -t "$1" Enter
    return 0
  fi
  return 1
}

CODEX_PANES=""
office_i=0
for id in $(reg agents); do
  role="$(reg role "$id")"; cli="$(reg cli "$id")"; model="$(reg model "$id")"
  launch="$(cli_launch_cmd "$cli" "$model")"
  if [ "$role" = "ceo" ]; then
    pane="$ORCH:main.0"
  else
    # one pane per worker, created by splitting the office window
    if [ "$MODE" = go ] && [ "$office_i" -gt 0 ]; then
      tmux split-window -t "$WORK:agents" >/dev/null 2>&1 || true
      tmux select-layout -t "$WORK:agents" tiled >/dev/null 2>&1 || true
    fi
    pane="$WORK:agents.$office_i"
    office_i=$((office_i + 1))
  fi

  plan "PANE $pane agent=$id role=$role cli=$cli model=${model:-<default>}"
  plan "LAUNCH $pane :: $launch"
  plan "WATCH  $id $pane $cli"
  run "tmux set-option -p -t '$pane' @agent_id '$id'"
  run "tmux set-option -p -t '$pane' @agent_role '$role'"
  run "tmux set-option -p -t '$pane' @agent_cli '$cli'"
  run "tmux send-keys -t '$pane' \"cd '$ROOT' && $launch\" Enter"
  run "nohup bash '$ROOT/scripts/inbox_watcher.sh' '$id' '$pane' '$cli' >'$ROOT/logs/watcher_$id.log' 2>&1 &"
  [ "$cli" = "codex" ] && CODEX_PANES="$CODEX_PANES $pane"
done

# Settle codex first-run prompts (the hook-trust prompt is already bypassed by the
# launch flag; this catches the occasional "Update available?" prompt). Bounded.
if [ "$MODE" = go ] && [ -n "$CODEX_PANES" ]; then
  plan "settling codex prompts…"
  for _try in 1 2 3 4 5 6 7 8; do
    for p in $CODEX_PANES; do dismiss_codex_update "$p" || true; done
    sleep 1
  done
fi

if [ "$MODE" = dry ]; then
  plan "== dry-run only. Re-run with --go to launch for real (starts paid agents). =="
fi
