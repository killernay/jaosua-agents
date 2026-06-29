#!/usr/bin/env python3
"""ratelimit.py — rate-limit monitor WITH A REAL ACTION (PRD §10.3(c) / §11 Phase 7).

The reference (`ratelimit_check.sh`) only PRINTED warnings. This module takes an
action: when an agent's CLI is at/over a critical usage threshold it writes a
pause marker `queue/.paused/{agent}` so the assignment layer can skip that agent,
and removes the marker when the CLI recovers. It also prints a failover hint —
which idle same-role agent on a DIFFERENT cli could take over — and emits a
structured snapshot at `queue/.state/ratelimit.json`.

Usage signal model: quota is shared per-CLI (same account drives every agent on a
cli), so usage is keyed by cli, not by agent — matching the reference's
dedup-by-cli design. The probe is injectable for determinism:
  * env JAOSUA_USAGE_FILE -> JSON {"<cli>": {"utilization": <0..100>}, ...}
  * unset                 -> stub: every cli reports "unknown" (no action taken)
A malformed usage file FAILS LOUD (no silent default).

Identity/role/cli are resolved ONLY through registry.py (the single source of
truth) — never by string-matching an id — so renaming an agent stays a data edit.

  python scripts/ratelimit.py            # run a check (reads JAOSUA_USAGE_FILE if set)
"""
import json
import os
import subprocess
import sys
from datetime import datetime

# Re-exec under the project venv if PyYAML is missing, so a plain
# `python scripts/ratelimit.py` works from any shell (PyYAML lives in .venv).
try:
    import yaml  # noqa: F401
except ModuleNotFoundError:
    _venv = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                         ".venv", "bin", "python3")
    if os.path.exists(_venv) and not os.environ.get("_JAOSUA_REEXEC"):
        os.environ["_JAOSUA_REEXEC"] = "1"
        os.execv(_venv, [_venv] + sys.argv)
    raise

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REGISTRY = os.path.join(ROOT, "scripts", "registry.py")
PAUSED_DIR = os.path.join(ROOT, "queue", ".paused")
STATE_DIR = os.path.join(ROOT, "queue", ".state")
TASKS_DIR = os.path.join(ROOT, "queue", "tasks")
SNAPSHOT = os.path.join(STATE_DIR, "ratelimit.json")

# utilization = percent of quota CONSUMED (0..100). Higher is worse.
WARN = 80
CRITICAL = 95


def reg(*args):
    """Resolve a fact via registry.py — the mandated single source of truth.
    ponytail: one subprocess per fact; fine for an occasional monitor. If this
    ever runs hot, add a batch subcommand to registry.py rather than parsing ids.
    """
    out = subprocess.run([sys.executable, REGISTRY] + list(args),
                         capture_output=True, text=True)
    if out.returncode != 0:
        raise SystemExit("ratelimit: registry %s failed: %s"
                         % (" ".join(args), out.stderr.strip()))
    return out.stdout.strip()


def load_usage():
    """Return {cli: utilization_or_None}. FAIL LOUD on a malformed usage file.
    No env file -> stub: empty mapping (every cli resolves to unknown)."""
    path = os.environ.get("JAOSUA_USAGE_FILE")
    if not path:
        return {}
    try:
        with open(path, "r", encoding="utf-8") as f:
            raw = json.load(f)
    except (OSError, ValueError) as e:
        raise SystemExit("ratelimit: cannot read usage file %r: %s" % (path, e))
    if not isinstance(raw, dict):
        raise SystemExit("ratelimit: usage file %r must be a JSON object of "
                         "{cli: {utilization: N}}" % path)
    usage = {}
    for cli, sig in raw.items():
        if not isinstance(sig, dict):
            raise SystemExit("ratelimit: usage[%r] must be an object, got %r"
                             % (cli, sig))
        if "utilization" not in sig:
            usage[cli] = None  # explicit unknown for this cli
            continue
        u = sig["utilization"]
        if isinstance(u, bool) or not isinstance(u, (int, float)):
            raise SystemExit("ratelimit: usage[%r].utilization must be a number, "
                             "got %r" % (cli, u))
        usage[cli] = u
    return usage


def level_for(util):
    if util is None:
        return "unknown"
    if util >= CRITICAL:
        return "critical"
    if util >= WARN:
        return "warn"
    return "ok"


def is_idle(agent):
    """True if the agent's task slot is status: idle (flat schema). Missing or
    unreadable slot -> not a confirmable takeover candidate."""
    path = os.path.join(TASKS_DIR, "%s.yaml" % agent)
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = yaml.safe_load(f) or {}
    except OSError:
        return False
    return data.get("status") == "idle"


def main():
    # Validate the usage file BEFORE any marker mutation, so a malformed file
    # never leaves partial side effects.
    usage = load_usage()

    agents = [a for a in reg("agents").splitlines() if a]
    cli_of = {a: reg("cli", a) for a in agents}
    role_of = {a: reg("role", a) for a in agents}
    level_of = {a: level_for(usage.get(cli_of[a])) for a in agents}

    os.makedirs(PAUSED_DIR, exist_ok=True)
    os.makedirs(STATE_DIR, exist_ok=True)

    now = datetime.now().astimezone().isoformat(timespec="seconds")
    paused = [a for a in agents if level_of[a] == "critical"]
    pause_set = set(paused)

    records = []
    for a in agents:
        marker = os.path.join(PAUSED_DIR, a)
        lvl = level_of[a]
        if lvl == "critical":
            with open(marker, "w", encoding="utf-8") as f:
                f.write("cli=%s utilization=%s at %s\n"
                        % (cli_of[a], usage.get(cli_of[a]), now))
            action = "paused"
        elif lvl in ("ok", "warn"):
            # Definitive non-critical signal -> recovered: drop a stale marker.
            if os.path.exists(marker):
                os.remove(marker)
                action = "resumed"
            else:
                action = "-"
        else:  # unknown -> we don't know; leave any existing marker untouched.
            action = "-"
        records.append({
            "id": a, "role": role_of[a], "cli": cli_of[a],
            "utilization": usage.get(cli_of[a]), "level": lvl, "action": action,
        })

    # Failover hints: for each paused agent, an idle same-role agent on a
    # different cli (i.e. not on a paused/critical cli) that could take over.
    # Eligibility is CLI-level (pause_set), independent of marker churn above.
    failover = []
    for a in paused:
        cand = next((b for b in agents
                     if b != a
                     and role_of[b] == role_of[a]
                     and b not in pause_set
                     and is_idle(b)), None)
        if cand:
            failover.append({"agent": a, "candidate": cand})

    # --- structured record (snapshot the assignment layer / dashboard can read) ---
    snapshot = {
        "timestamp": now,
        "thresholds": {"warn": WARN, "critical": CRITICAL},
        "agents": records,
        "paused": paused,
        "failover": failover,
    }
    tmp = SNAPSHOT + ".tmp"
    with open(tmp, "w", encoding="utf-8") as f:
        json.dump(snapshot, f, indent=2)
    os.replace(tmp, SNAPSHOT)

    # --- status table + failover hints (stdout) ---
    print("== rate limit (%s) | warn>=%d crit>=%d ==" % (now, WARN, CRITICAL))
    print("%-10s %-9s %-7s %-6s %-9s %s"
          % ("AGENT", "ROLE", "CLI", "UTIL", "LEVEL", "ACTION"))
    for r in records:
        u = "?" if r["utilization"] is None else ("%g%%" % r["utilization"])
        print("%-10s %-9s %-7s %-6s %-9s %s"
              % (r["id"], r["role"], r["cli"], u, r["level"], r["action"]))
    for fo in failover:
        print("FAILOVER %s -> %s (idle %s on %s)"
              % (fo["agent"], fo["candidate"],
                 role_of[fo["candidate"]], cli_of[fo["candidate"]]))
    return 0


if __name__ == "__main__":
    sys.exit(main())
