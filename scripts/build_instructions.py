#!/usr/bin/env python3
"""build_instructions.py [--locale en|th] [--check]

Composes the per-(cli,role) instruction files from a SINGLE source set
(roles/ + personas/ + common/ + cli/) — PRD §10.6. One parameterized function,
not the reference's four near-duplicate sed pipelines, and the Claude-path and
Codex-path share the exact same role/persona/common body (only the cli/ note
differs), so the reference's 724-1252 line drift between CLIs cannot recur.

  (no args)        regenerate generated/* + CLAUDE.md + AGENTS.md for theme locale
  --locale en|th   override the locale
  --check          regenerate in memory and fail if it differs from disk (CI gate)
"""
import os
import sys

import yaml

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CLIS = ["claude", "codex"]          # v1
COMMON = ["protocol", "task_flow", "forbidden_actions"]


def _read(*parts):
    with open(os.path.join(ROOT, *parts), encoding="utf-8") as f:
        return f.read().rstrip() + "\n"


def _theme():
    with open(os.path.join(ROOT, "config", "theme.yaml"), encoding="utf-8") as f:
        return yaml.safe_load(f)


def roles_to_build(theme):
    return [r for r, v in theme["roles"].items() if not v.get("human")]


def compose(cli, role, locale, theme):
    """The ONE composition function — same body for every cli; only cli/ differs."""
    disp = theme["roles"][role].get("display_%s" % locale) or role
    out = [
        "<!-- GENERATED — do not edit. Edit roles/ personas/ common/ cli/ and run",
        "     scripts/build_instructions.py. -->",
        "# jaosua-agents · %s (%s) · cli=%s · locale=%s" % (disp, role, cli, locale),
        "",
        _read("roles", "%s.md" % role),
        "\n## Persona\n",
        _read("personas", "%s.%s.md" % (role, locale)),
    ]
    for c in COMMON:
        out.append(_read("common", "%s.md" % c))
    out.append(_read("cli", "%s.md" % cli))
    return "\n".join(out).rstrip() + "\n"


BOOTSTRAP = """\
<!-- GENERATED — do not edit. Run scripts/build_instructions.py. -->
# jaosua-agents — agent bootstrap ({cli})

Auto-loaded every session. Before anything else (all three identifiers are stamped
on your tmux pane by the launcher — no Python or tools needed):

1. **Identify yourself:**
   `id=$(tmux display-message -t "$TMUX_PANE" -p '#{{@agent_id}}')`
   `role=$(tmux display-message -t "$TMUX_PANE" -p '#{{@agent_role}}')`
   `cli=$(tmux display-message -t "$TMUX_PANE" -p '#{{@agent_cli}}')`
2. **Read your full instructions:** `generated/<cli>-<role>.md`  (for you: `generated/{cli}-$role.md`)
3. **Read shared memory:** `memory/MEMORY.md`

Follow them exactly. Never signal task completion in prose — emit the
`<<DONE:{{task_id}}>>` / `<<ERROR:{{task_id}}>>` sentinel and write your report YAML.
"""


def build(locale):
    """Return {relpath: content} for every artifact."""
    theme = _theme()
    arts = {}
    for cli in CLIS:
        for role in roles_to_build(theme):
            arts["generated/%s-%s.md" % (cli, role)] = compose(cli, role, locale, theme)
    arts["CLAUDE.md"] = BOOTSTRAP.format(cli="claude")
    arts["AGENTS.md"] = BOOTSTRAP.format(cli="codex")
    return arts


def main(argv):
    locale = None
    check = False
    i = 0
    while i < len(argv):
        if argv[i] == "--locale":
            locale = argv[i + 1]; i += 2
        elif argv[i] == "--check":
            check = True; i += 1
        else:
            print("unknown arg: %s" % argv[i], file=sys.stderr); return 2
    if locale is None:
        locale = _theme().get("locale", "en")

    arts = build(locale)

    if check:
        drift = []
        for rel, content in arts.items():
            path = os.path.join(ROOT, rel)
            on_disk = open(path, encoding="utf-8").read() if os.path.exists(path) else None
            if on_disk != content:
                drift.append(rel)
        if drift:
            print("INSTRUCTIONS OUT OF SYNC (run build_instructions.py): %s" % ", ".join(sorted(drift)),
                  file=sys.stderr)
            return 1
        print("instructions in sync (locale=%s)" % locale)
        return 0

    os.makedirs(os.path.join(ROOT, "generated"), exist_ok=True)
    for rel, content in arts.items():
        with open(os.path.join(ROOT, rel), "w", encoding="utf-8") as f:
            f.write(content)
    print("built %d instruction artifacts (locale=%s)" % (len(arts), locale))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
