#!/usr/bin/env python3
"""pretrust.py [project_dir]

Pre-accept the "trust this folder?" prompt for BOTH supported CLIs so a launched
agent lands at the prompt instead of blocking on a trust screen (the gap the real
E2E surfaced). Idempotent and surgical:
- claude: ~/.claude.json -> projects[path] trust flags (atomic full rewrite).
- codex:  ~/.codex/config.toml -> append a [projects."path"] trust table ONLY if
          absent (append-only — never re-parses/rewrites the TOML, so other tables
          and secrets are untouched).

No-op-safe: a missing config file prints a notice and returns 0 (the launcher
proceeds; the agent just shows its dialog as before).
"""
import json
import os
import sys
import tempfile

CLAUDE_CONFIG = os.path.expanduser("~/.claude.json")
CODEX_CONFIG = os.path.expanduser("~/.codex/config.toml")
TRUST_KEYS = {
    "hasTrustDialogAccepted": True,
    "hasCompletedProjectOnboarding": True,
}


def trust_claude(project, config=None):
    config = config or CLAUDE_CONFIG
    if not os.path.exists(config):
        print("pretrust[claude]: %s not found; skipping" % config)
        return 0
    try:
        with open(config, encoding="utf-8") as f:
            data = json.load(f)
    except (ValueError, OSError) as e:
        print("pretrust[claude]: could not read %s (%s); skipping" % (config, e))
        return 0
    entry = data.setdefault("projects", {}).setdefault(project, {})
    if all(entry.get(k) == v for k, v in TRUST_KEYS.items()):
        print("pretrust[claude]: %s already trusted" % project)
        return 0
    entry.update(TRUST_KEYS)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(config), suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=2)
        os.replace(tmp, config)
    except OSError as e:
        os.unlink(tmp)
        print("pretrust[claude]: write failed (%s); skipping" % e)
        return 0
    print("pretrust[claude]: trusted %s" % project)
    return 0


def trust_codex(project, config=None):
    config = config or CODEX_CONFIG
    if not os.path.exists(config):
        print("pretrust[codex]: %s not found; skipping" % config)
        return 0
    try:
        with open(config, encoding="utf-8") as f:
            text = f.read()
    except OSError as e:
        print("pretrust[codex]: could not read %s (%s); skipping" % (config, e))
        return 0
    # append-only: never rewrite the TOML (it holds auth-adjacent tables). A new
    # top-level [projects."path"] table appended at EOF is valid TOML.
    header = '[projects."%s"]' % project
    if header in text:
        print("pretrust[codex]: %s already trusted" % project)
        return 0
    block = "\n%s\ntrust_level = \"trusted\"\n" % header
    try:
        with open(config, "a", encoding="utf-8") as f:
            f.write(block)
    except OSError as e:
        print("pretrust[codex]: append failed (%s); skipping" % e)
        return 0
    print("pretrust[codex]: trusted %s" % project)
    return 0


def main(argv):
    project = os.path.abspath(argv[0]) if argv else os.getcwd()
    trust_claude(project)
    trust_codex(project)
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
