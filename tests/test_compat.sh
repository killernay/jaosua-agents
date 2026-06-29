#!/usr/bin/env bash
# Assert-based self-check for lib/compat.sh. No bats dependency.
# Run directly, or via `make compat` (which also runs it under /bin/bash to
# prove bash-3.2 safety on macOS).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=../lib/compat.sh
. "$HERE/../lib/compat.sh"

fail=0
assert_eq() { # <actual> <expected> <msg>
  if [ "$1" != "$2" ]; then
    printf 'FAIL: %s (got %q, want %q)\n' "$3" "$1" "$2" >&2
    fail=1
  fi
}
assert_rc() { # <expected_rc> <actual_rc> <msg>
  if [ "$1" != "$2" ]; then
    printf 'FAIL: %s (rc %s, want %s)\n' "$3" "$2" "$1" >&2
    fail=1
  fi
}

assert_eq "$(lc 'HeLLo WORLD')" "hello world" "lc lowercases"
assert_eq "$(uc 'HeLLo world')" "HELLO WORLD" "uc uppercases"

require_cmd sh >/dev/null 2>&1; assert_rc 0 $? "require_cmd finds sh"
require_cmd __definitely_not_a_cmd__ >/dev/null 2>&1; assert_rc 1 $? "require_cmd misses bogus"

assert_bash_floor; assert_rc 0 $? "bash floor satisfied"

if [ "$fail" -eq 0 ]; then
  printf 'compat OK (bash %s)\n' "${BASH_VERSION:-unknown}"
fi
exit "$fail"
