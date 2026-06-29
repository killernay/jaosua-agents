#!/usr/bin/env bash
# inbox_write.sh <target> <content> <type> <from>
# The SOLE writer for queue/inbox/{target}.yaml. Locked + atomic (PRD §10.4, RACE-001).
# Ported from multi-agent-shogun's proven pattern: two-layer lock (mkdir + flock),
# atomic tmp+os.replace, self-send reject, overflow cap. English rewrite.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
# shellcheck source=../lib/compat.sh
. "$ROOT/lib/compat.sh"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"

TARGET="${1:-}"; CONTENT="${2:-}"; TYPE="${3:-}"; FROM="${4:-}"
if [ -z "$TARGET" ] || [ -z "$CONTENT" ] || [ -z "$TYPE" ] || [ -z "$FROM" ]; then
  echo "usage: inbox_write.sh <target> <content> <type> <from>" >&2
  exit 1
fi
if [ "$FROM" = "$TARGET" ]; then
  echo "ERROR: self-send rejected (from == target == $FROM)" >&2
  exit 1
fi

INBOX_DIR="$ROOT/queue/inbox"
mkdir -p "$INBOX_DIR"
INBOX="$INBOX_DIR/$TARGET.yaml"
[ -f "$INBOX" ] || printf 'messages: []\n' > "$INBOX"

MSG_ID="msg_$(date +%Y%m%d_%H%M%S)_$(od -An -N4 -tx1 /dev/urandom | tr -d ' \n')"
TIMESTAMP="$(date +%Y-%m-%dT%H:%M:%S%z)"

# --- lock: mkdir spin (cross-process) then flock if available ---
LOCKDIR="$INBOX.lock.d"
tries=0
until mkdir "$LOCKDIR" 2>/dev/null; do
  tries=$((tries + 1))
  [ "$tries" -ge 50 ] && { echo "ERROR: inbox lock timeout for $TARGET" >&2; exit 1; }
  sleep 0.1
done
trap 'rmdir "$LOCKDIR" 2>/dev/null || true' EXIT

append_msg() {
  "$PY" - "$INBOX" "$MSG_ID" "$FROM" "$TIMESTAMP" "$TYPE" "$CONTENT" <<'PYEOF'
import os, sys, tempfile, yaml
inbox, msg_id, frm, ts, mtype, content = sys.argv[1:7]
try:
    with open(inbox) as f:
        data = yaml.safe_load(f) or {}
except FileNotFoundError:
    data = {}
msgs = data.get("messages") or []
msgs.append({"id": msg_id, "from": frm, "timestamp": ts,
             "type": mtype, "content": content, "read": False})
# overflow cap: keep all unread + newest 30 read, max 50
if len(msgs) > 50:
    unread = [m for m in msgs if not m.get("read")]
    read = [m for m in msgs if m.get("read")][-30:]
    msgs = unread + read
data["messages"] = msgs
fd, tmp = tempfile.mkstemp(dir=os.path.dirname(inbox), suffix=".tmp")
with os.fdopen(fd, "w") as f:
    yaml.safe_dump(data, f, allow_unicode=True, sort_keys=False)
os.replace(tmp, inbox)   # atomic
PYEOF
}

if command -v flock >/dev/null 2>&1; then
  exec 200>"$INBOX.lock"
  flock -w 5 200 || { echo "ERROR: flock timeout for $TARGET" >&2; exit 1; }
  append_msg
else
  append_msg
fi

echo "$MSG_ID"
