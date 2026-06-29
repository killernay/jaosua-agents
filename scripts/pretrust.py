#!/usr/bin/env python3
"""pretrust.py [project_dir]

Pre-accept the Claude Code "trust this folder?" onboarding dialog for a project so a
launched agent lands at the prompt instead of blocking on the trust screen (the gap
the real E2E surfaced). Idempotent; touches ONLY this project's entry in ~/.claude.json
and writes atomically (preserves every other key / all other projects).

No-op-safe: if ~/.claude.json is missing or unreadable, it prints a notice and exits 0
(the launcher proceeds; the agent will just show the dialog as before).
"""
import json
import os
import sys
import tempfile

CONFIG = os.path.expanduser("~/.claude.json")
TRUST_KEYS = {
    "hasTrustDialogAccepted": True,
    "hasCompletedProjectOnboarding": True,
}


def main(argv):
    project = os.path.abspath(argv[0]) if argv else os.getcwd()
    if not os.path.exists(CONFIG):
        print("pretrust: %s not found; skipping (agent will show the trust dialog)" % CONFIG)
        return 0
    try:
        with open(CONFIG, encoding="utf-8") as f:
            data = json.load(f)
    except (ValueError, OSError) as e:
        print("pretrust: could not read %s (%s); skipping" % (CONFIG, e))
        return 0

    projects = data.setdefault("projects", {})
    entry = projects.setdefault(project, {})
    changed = False
    for k, v in TRUST_KEYS.items():
        if entry.get(k) != v:
            entry[k] = v
            changed = True

    if not changed:
        print("pretrust: %s already trusted" % project)
        return 0

    # atomic write — never leave a half-written ~/.claude.json
    d = os.path.dirname(CONFIG)
    fd, tmp = tempfile.mkstemp(dir=d, suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2)
        os.replace(tmp, CONFIG)
    except OSError as e:
        os.unlink(tmp)
        print("pretrust: write failed (%s); skipping" % e)
        return 0
    print("pretrust: trusted %s" % project)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
