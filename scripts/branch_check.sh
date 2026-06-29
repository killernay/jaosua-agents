#!/usr/bin/env bash
# branch_check.sh — CLI for the branch-drift guardrail (PRD §9 P2.11).
#
# Runs the health check (warns loudly if the policy is unconfigured), then a
# READ-ONLY drift report over every monitored repo. Detection only: it never
# deletes, pushes, or merges. --dry-run is the DEFAULT and the only behavior;
# the flag is accepted for explicitness and changes nothing.
#
#   branch_check.sh [--dry-run] [--fetch] [--config PATH]
#
# --fetch (opt-in) refreshes remote-tracking refs before scanning. Off by
# default so the check needs no network (tests run with NO network).
set -u

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
# shellcheck source=../lib/branch_policy.sh
. "$SCRIPT_DIR/lib/branch_policy.sh"

FETCH=0

usage() {
  cat <<'EOF'
Usage: branch_check.sh [--dry-run] [--fetch] [--config PATH]

Reports local + remote branches that are not in branch_policy.allowed_long_lived
and whose last commit is older than branch_policy.max_age_seconds.

  --dry-run     no-op (this script never mutates anything; this is the default)
  --no-fetch    no-op alias (fetching is already off by default)
  --fetch       refresh remote refs first (opt-in; needs network)
  --config PATH use an alternate branch_policy.yaml
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --dry-run)  shift ;;                                 # always-on; no effect
    --no-fetch) shift ;;                                 # default already; no-op alias
    --fetch)    FETCH=1; shift ;;
    --config)  BRANCH_POLICY_CONFIG="$2"; shift 2 ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
done

# Preflight: fail loud if the guardrail is unconfigured (fixes silent-off).
if ! branch_policy_health; then
  exit 1
fi

rc=0
while IFS= read -r repo; do
  [ -z "$repo" ] && continue
  if [ "$FETCH" = "1" ]; then
    resolved="$(branch_policy_resolve_repo "$repo")"
    if branch_policy_is_git_repo "$resolved"; then
      git -C "$resolved" fetch --all --prune --quiet || \
        printf '[WARN] fetch failed (continuing read-only): %s\n' "$resolved" >&2
    fi
  fi
  branch_policy_drift_check "$repo" || rc=1
done <<EOF
$(branch_policy_query repos)
EOF

exit "$rc"
