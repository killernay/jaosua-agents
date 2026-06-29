#!/usr/bin/env bash
# escalation.sh — the time-based wake-up escalation ladder (PRD §10.8 M8/M10).
#
# Pure, side-effect-free decision functions so they can be unit-tested without
# tmux or real timing (the reference baked these thresholds deep inside a 1369-line
# daemon, untestable in isolation). The daemon (later) calls these to decide what
# keystrokes to send; the parity tests call them directly.
#
# Phases by age = (now - first_unread_seen):
#   age <  PHASE1            -> nudge   (standard "inboxN")
#   PHASE1 <= age < PHASE2   -> escape  (Escape + recovery nudge)
#   age >= PHASE2            -> clear   (context reset) — gated by a cooldown
ESCALATE_PHASE1="${ESCALATE_PHASE1:-120}"      # seconds
ESCALATE_PHASE2="${ESCALATE_PHASE2:-240}"      # seconds
ESCALATE_COOLDOWN="${ESCALATE_COOLDOWN:-300}"  # min seconds between /clear

# escalation_phase <age_seconds> -> nudge|escape|clear
escalation_phase() {
  age="$1"
  if [ "$age" -lt "$ESCALATE_PHASE1" ]; then
    printf 'nudge\n'
  elif [ "$age" -lt "$ESCALATE_PHASE2" ]; then
    printf 'escape\n'
  else
    printf 'clear\n'
  fi
}

# should_send_clear <last_clear_ts> <now> -> rc 0 if a /clear is allowed now.
# A last_clear_ts of 0 means "never cleared" -> allowed.
should_send_clear() {
  last="$1"; now="$2"
  if [ "$last" -eq 0 ]; then return 0; fi
  if [ "$((now - last))" -ge "$ESCALATE_COOLDOWN" ]; then return 0; fi
  return 1
}
