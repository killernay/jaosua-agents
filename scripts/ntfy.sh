#!/usr/bin/env bash
# ntfy.sh — push a notification to an ntfy topic (peripheral).
#
# Config: ntfy_topic (+ optional ntfy_server, default https://ntfy.sh) are read
# from config/settings.yaml IF present. If no topic is configured, this is a
# NO-OP that exits 0 with a notice — a push is best-effort and must never fail a
# workflow. A settings.yaml that exists but is malformed YAML is a real error and
# is surfaced (FAIL LOUD), not swallowed into the no-op path.
#
# Transport is injectable for tests: with JAOSUA_NTFY_DRYRUN=1 the would-send
# request (topic, title, message, priority) is appended to JAOSUA_NTFY_LOG
# instead of being POSTed via curl, so tests run with no network.
#
# Usage: ntfy.sh <message> [title] [priority]
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=../lib/compat.sh
. "$ROOT/lib/compat.sh"
SETTINGS="${JAOSUA_NTFY_SETTINGS:-$ROOT/config/settings.yaml}"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"

MESSAGE="${1:-}"
TITLE="${2:-}"
PRIORITY="${3:-}"

if [ -z "$MESSAGE" ]; then
  echo "ntfy: usage: ntfy.sh <message> [title] [priority]" >&2
  exit 2
fi

# No settings file at all -> nothing configured -> clean no-op.
if [ ! -f "$SETTINGS" ]; then
  echo "ntfy not configured (no $SETTINGS); skipping push" >&2
  exit 0
fi

# Read both keys in one PyYAML pass. yaml.safe_load fails loud on malformed YAML
# (non-zero exit) so a parse error is never mistaken for "not configured".
SETTINGS_OUT="$("$PY" - "$SETTINGS" <<'PYEOF'
import sys, yaml
with open(sys.argv[1]) as f:
    d = yaml.safe_load(f) or {}
print(d.get("ntfy_topic") or "")
print(d.get("ntfy_server") or "")
PYEOF
)" || { echo "ntfy: failed to parse $SETTINGS (malformed YAML?)" >&2; exit 1; }

TOPIC="$(printf '%s\n' "$SETTINGS_OUT" | sed -n '1p')"
SERVER="$(printf '%s\n' "$SETTINGS_OUT" | sed -n '2p')"
SERVER="${SERVER:-https://ntfy.sh}"

if [ -z "$TOPIC" ]; then
  echo "ntfy not configured (no ntfy_topic in $SETTINGS); skipping push" >&2
  exit 0
fi

URL="${SERVER%/}/$TOPIC"

# Dry-run transport: record the request, send nothing. Lets tests verify behavior
# with no network.
if [ "${JAOSUA_NTFY_DRYRUN:-}" = "1" ]; then
  LOG="${JAOSUA_NTFY_LOG:-}"
  if [ -z "$LOG" ]; then
    echo "ntfy: JAOSUA_NTFY_DRYRUN=1 but JAOSUA_NTFY_LOG is unset" >&2
    exit 1
  fi
  {
    printf 'topic=%s\n' "$TOPIC"
    printf 'title=%s\n' "$TITLE"
    printf 'priority=%s\n' "$PRIORITY"
    printf 'message=%s\n' "$MESSAGE"
    printf -- '---\n'
  } >> "$LOG"
  exit 0
fi

# Real transport. Only POST a message body — never pipe curl to a shell.
require_cmd curl || exit 1
HEADERS=()
[ -n "$TITLE" ] && HEADERS+=(-H "Title: $TITLE")
[ -n "$PRIORITY" ] && HEADERS+=(-H "Priority: $PRIORITY")
# ${HEADERS[@]+...} expands to nothing when the array is empty — safe under
# `set -u` on bash 3.2 (a bare "${HEADERS[@]}" would be an unbound-var error).
curl -s ${HEADERS[@]+"${HEADERS[@]}"} -H "Tags: jaosua" -d "$MESSAGE" "$URL" >/dev/null
