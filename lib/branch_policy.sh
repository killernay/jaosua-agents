#!/usr/bin/env bash
# branch_policy.sh — branch-drift DETECTION helpers (PRD §9 P2.11, §10.4 #6).
#
# Read-only. This module DETECTS and REPORTS branches that drift from policy.
# It NEVER deletes, pushes, fetches-by-default, or merges — honoring the
# CLAUDE.md destructive bans (D003 no force-push, D004 no reset/clean). The
# reference shipped this dormant (no config) and failed silently; here the
# config is committed (config/branch_policy.yaml) and branch_policy_health()
# warns loudly when it is missing/empty.
#
# bash 3.2 safe: no declare -A, no ${var,,}, no mapfile. Config is read via the
# project venv python + PyYAML (fail loud if absent), never hand-parsed.

BRANCH_POLICY_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")/.." && pwd)"
BRANCH_POLICY_CONFIG="${BRANCH_POLICY_CONFIG:-$BRANCH_POLICY_ROOT/config/branch_policy.yaml}"

branch_policy_python() {
  if [ -x "$BRANCH_POLICY_ROOT/.venv/bin/python3" ]; then
    printf '%s\n' "$BRANCH_POLICY_ROOT/.venv/bin/python3"
  else
    command -v python3
  fi
}

# branch_policy_query <query> — read one field from config/branch_policy.yaml.
# Queries: health | allowed | primary | short_lived_pattern | max_age_seconds | repos
# FAILS LOUD (non-zero + stderr message) if the config is missing, unparseable,
# or a required field is empty. Never falls back to a silent default.
branch_policy_query() {
  local query="$1"
  "$(branch_policy_python)" - "$BRANCH_POLICY_CONFIG" "$query" <<'PY'
import sys

try:
    import yaml
except Exception as exc:  # PyYAML missing -> fail loud, do not guess.
    raise SystemExit("PyYAML is required to read branch_policy: %s" % exc)

config_path, query = sys.argv[1], sys.argv[2]

try:
    with open(config_path, "r", encoding="utf-8") as fh:
        policy = yaml.safe_load(fh)
except FileNotFoundError:
    raise SystemExit("branch_policy config not found: %s" % config_path)
except Exception as exc:
    raise SystemExit("branch_policy config is unparseable (%s): %s" % (config_path, exc))

if not isinstance(policy, dict) or not policy:
    raise SystemExit("branch_policy config is empty: %s" % config_path)

allowed = policy.get("allowed_long_lived") or []
if not isinstance(allowed, list) or not allowed:
    raise SystemExit("branch_policy.allowed_long_lived must be a non-empty list")
allowed = [str(x) for x in allowed]

def max_age():
    v = policy.get("max_age_seconds")
    if v is None:
        raise SystemExit("branch_policy.max_age_seconds is required")
    return int(v)

def repos():
    r = policy.get("monitored_repos") or []
    if not isinstance(r, list) or not r:
        raise SystemExit("branch_policy.monitored_repos must be a non-empty list")
    paths = []
    for item in r:
        p = item.get("path") if isinstance(item, dict) else item
        if p:
            paths.append(str(p))
    if not paths:
        raise SystemExit("branch_policy.monitored_repos has no valid path entries")
    return paths

def pattern():
    p = policy.get("short_lived_pattern")
    if not p:
        raise SystemExit("branch_policy.short_lived_pattern is required")
    return str(p)

if query == "health":
    # Validate every required field; any failure SystemExits above.
    max_age(); repos(); pattern()
    print("ok")
elif query == "allowed":
    print("\n".join(allowed))
elif query == "primary":
    print(allowed[0])
elif query == "short_lived_pattern":
    print(pattern())
elif query == "max_age_seconds":
    print(max_age())
elif query == "repos":
    print("\n".join(repos()))
else:
    raise SystemExit("unknown branch_policy query: %s" % query)
PY
}

# branch_policy_health — rc 0 if the policy is configured and complete; else
# rc 1 plus a clear "NOT CONFIGURED" message on stderr (fixes the reference's
# silent-off guardrail). Safe to call as a preflight before any drift check.
branch_policy_health() {
  local out
  if out="$(branch_policy_query health 2>&1)" && [ "$out" = "ok" ]; then
    return 0
  fi
  printf 'branch_policy health: NOT CONFIGURED — %s\n' "$out" >&2
  printf '  (expected a valid config at: %s)\n' "$BRANCH_POLICY_CONFIG" >&2
  return 1
}

branch_policy_is_git_repo() {
  git -C "$1" rev-parse --git-dir >/dev/null 2>&1
}

# Resolve a monitored_repos entry to an absolute path. "." / relative paths are
# taken relative to the project root, not the caller's cwd.
branch_policy_resolve_repo() {
  case "$1" in
    /*) printf '%s\n' "$1" ;;
    *)  printf '%s\n' "$BRANCH_POLICY_ROOT/$1" ;;
  esac
}

# branch_policy_drift_check <repo_path> — read-only drift report for ONE repo.
# Scans local (refs/heads) + remote (refs/remotes) branches. A branch not in
# allowed_long_lived whose last commit is older than max_age_seconds is [DRIFT];
# a match against short_lived_pattern is labeled "stale short-lived". Prints a
# header + per-branch lines + a "drift=N" summary, then returns 0 (drift is a
# finding, not an error). Mutates nothing; does NOT fetch.
branch_policy_drift_check() {
  local repo="$1"
  repo="$(branch_policy_resolve_repo "$repo")"

  if ! branch_policy_is_git_repo "$repo"; then
    printf '[SKIP] not a git repo: %s\n' "$repo"
    return 0
  fi

  local max_age pattern allowed_list now
  max_age="$(branch_policy_query max_age_seconds)" || return 1
  pattern="$(branch_policy_query short_lived_pattern)" || return 1
  allowed_list="$(branch_policy_query allowed)" || return 1
  now="$(date +%s)"

  printf '== branch drift report: %s ==\n' "$repo"

  local drift=0 scope full short commit branch is_allowed line
  # Process substitution feeds the loop; for-each-ref is read-only.
  while IFS="$(printf '\t')" read -r full short commit; do
    [ -z "${short:-}" ] && continue
    case "$full" in
      */HEAD) continue ;;                 # skip symbolic HEAD refs
    esac

    case "$full" in
      refs/remotes/*) scope="remote"; branch="${short#*/}" ;;  # strip "origin/"
      *)              scope="local";  branch="$short" ;;
    esac

    # allowed_long_lived match (exact, line-by-line — no name string-matching).
    is_allowed=0
    while IFS= read -r a; do
      [ "$branch" = "$a" ] && { is_allowed=1; break; }
    done <<EOF
$allowed_list
EOF
    if [ "$is_allowed" = "1" ]; then
      printf '[OK] %-6s %-32s allowed_long_lived\n' "$scope" "$short"
      continue
    fi

    if [ -z "${commit:-}" ] || [ "$commit" = "0" ]; then
      printf '[SKIP] %-6s %-32s no commit timestamp\n' "$scope" "$short"
      continue
    fi

    local age=$((now - commit))
    if [ "$age" -gt "$max_age" ]; then
      drift=$((drift + 1))
      local kind="aged branch"
      if [ -n "$pattern" ] && printf '%s' "$branch" | grep -Eq "$pattern"; then
        kind="stale short-lived"
      fi
      printf '[DRIFT] %-6s %-32s %s (%ss old, limit=%ss)\n' \
        "$scope" "$short" "$kind" "$age" "$max_age"
    else
      printf '[OK] %-6s %-32s age=%ss\n' "$scope" "$short" "$age"
    fi
  done < <(git -C "$repo" for-each-ref \
            --format='%(refname)%09%(refname:short)%09%(committerdate:unix)' \
            refs/heads refs/remotes)

  printf 'drift=%s\n' "$drift"
  return 0
}
