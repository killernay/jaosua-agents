#!/usr/bin/env python3
"""registry.py — the single source of "who exists / what can they do" (PRD §10.1/10.2).

Replaces the reference system's scattered name-matching (`[ "$id" = "shogun" ]`,
`case ... ashigaru*)`, role→model `case` ladders). Role, capabilities, pane, cli are
read from config/theme.yaml + config/agents.yaml — never inferred from the id string.

CLI usage (called from bash hooks/launcher):
  registry.py role <id>            -> prints role name
  registry.py cli <id>             -> prints cli
  registry.py pane <id>            -> prints resolved tmux pane
  registry.py display <id> [loc]   -> prints display name (locale-aware)
  registry.py flag <id> <flag>     -> exit 0 if the role has <flag> truthy, else 1
  registry.py report-sink          -> prints the agent id whose role has report_sink
  registry.py agents               -> prints all agent ids (one per line)
"""
import os
import sys

# Re-exec under the project venv if the current interpreter lacks PyYAML, so that a
# plain `python scripts/registry.py ...` from an agent's shell works (PyYAML is in .venv).
# Use an env sentinel (not a path/realpath compare) to avoid an infinite loop — the
# venv's python3 is often a symlink to the base interpreter, so realpath would match.
try:
    import yaml  # noqa: F401
except ModuleNotFoundError:
    _venv = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                         ".venv", "bin", "python3")
    if os.path.exists(_venv) and not os.environ.get("_JAOSUA_REEXEC"):
        os.environ["_JAOSUA_REEXEC"] = "1"
        os.execv(_venv, [_venv] + sys.argv)
    raise

from validate_config import load_agents, load_theme, resolve_display


def _agent(agents, agent_id):
    for a in agents:
        if a.get("id") == agent_id:
            return a
    raise SystemExit("registry: unknown agent id: %s" % agent_id)


def role_of(agent_id):
    return _agent(load_agents()["agents"], agent_id)["role"]


def cli_of(agent_id):
    return _agent(load_agents()["agents"], agent_id).get("cli", "claude")


def pane_of(agent_id):
    theme = load_theme()
    a = _agent(load_agents()["agents"], agent_id)
    pane = theme["roles"][a["role"]].get("pane", "")
    if "{n}" in pane:
        pane = pane.replace("{n}", str(a.get("index", "")))
    return pane


def model_of(agent_id):
    """Resolve an agent's model.
    Explicit agents.yaml override wins. Otherwise the role default in theme.yaml
    applies ONLY to claude (those defaults — opus/sonnet — are Claude model names);
    a non-claude agent with no override gets "" so its own CLI default is used.
    """
    a = _agent(load_agents()["agents"], agent_id)
    if a.get("model"):
        return a["model"]
    if cli_of(agent_id) == "claude":
        return load_theme()["roles"][a["role"]].get("model", "")
    return ""


def role_flag(agent_id, flag):
    theme = load_theme()
    role = role_of(agent_id)
    return bool(theme["roles"][role].get(flag, False))


def report_sink():
    """The agent id whose role is flagged report_sink (completion notices route here)."""
    theme = load_theme()
    agents = load_agents()["agents"]
    sink_roles = [r for r, v in theme["roles"].items() if v.get("report_sink")]
    for a in agents:
        if a["role"] in sink_roles:
            return a["id"]
    return ""


def main(argv):
    if not argv:
        print(__doc__)
        return 2
    cmd = argv[0]
    if cmd == "role":
        print(role_of(argv[1]))
    elif cmd == "cli":
        print(cli_of(argv[1]))
    elif cmd == "model":
        print(model_of(argv[1]))
    elif cmd == "pane":
        print(pane_of(argv[1]))
    elif cmd == "display":
        loc = argv[2] if len(argv) > 2 else None
        print(resolve_display(role_of(argv[1]), loc))
    elif cmd == "flag":
        return 0 if role_flag(argv[1], argv[2]) else 1
    elif cmd == "report-sink":
        print(report_sink())
    elif cmd == "session":
        # session orchestrator|workers -> tmux session name from theme.yaml
        print(load_theme().get("sessions", {}).get(argv[1], ""))
    elif cmd == "agents":
        for a in load_agents()["agents"]:
            print(a["id"])
    else:
        print("registry: unknown command %r" % cmd, file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
