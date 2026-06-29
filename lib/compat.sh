#!/usr/bin/env bash
# compat.sh — portability shim (PRD §10.7)
#
# The reference system used bash-4-only syntax (${var,,}, declare -A) under a
# `#!/usr/bin/env bash` shebang, so on stock macOS (bash 3.2) it failed at
# runtime — every agent silently degraded to claude with "Invalid CLI type ''".
#
# This project targets bash 3.2+ and uses NO bash-4-only syntax. Use these
# helpers instead of ${,,} / ${^^} / declare -A so the same code runs on macOS
# and Linux without re-exec.

# lc <string> — lowercase, portable (replaces ${var,,})
lc() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }

# uc <string> — uppercase, portable (replaces ${var^^})
uc() { printf '%s' "$1" | tr '[:lower:]' '[:upper:]'; }

# require_cmd <cmd> [install-hint] — fail loud if a dependency is missing.
require_cmd() {
  if ! command -v "$1" >/dev/null 2>&1; then
    printf 'ERROR: required command not found: %s%s\n' \
      "$1" "${2:+ (install: $2)}" >&2
    return 1
  fi
}

# assert_bash_floor — informational floor check. We need 3.2+, not 4+.
assert_bash_floor() {
  if [ -n "${BASH_VERSINFO:-}" ] && [ "${BASH_VERSINFO[0]}" -lt 3 ]; then
    printf 'ERROR: bash >= 3.2 required (found %s)\n' "${BASH_VERSION:-unknown}" >&2
    return 1
  fi
}
