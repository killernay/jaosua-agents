#!/usr/bin/env python3
"""validate_config.py — fail-loud config validation (PRD §10, P0/P1 weak points).

The reference system degraded silently: a bad cli type, a status-enum drift, or a
role typo became a quiet fallback. Here, anything inconsistent is a hard error.

Checks:
  1. theme.yaml / agents.yaml / status.yaml load.
  2. schema/*.json are valid JSON (and valid draft-07 if jsonschema present).
  3. status-enum drift guard: task + report schemas == config/status.yaml.
  4. every agent.role exists in theme.roles; ids unique; staff index in 1..count.
  5. cli is one of the v1-supported set (claude, codex).
  6. panes resolve.

Importable: load_theme/load_agents/load_status/resolve_display/validate().
"""
import json
import os
import sys

import yaml

V1_CLIS = ("claude", "codex")
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _p(*parts):
    return os.path.join(ROOT, *parts)


def load_yaml(path):
    with open(path, "r", encoding="utf-8") as f:
        return yaml.safe_load(f)


def load_theme():
    return load_yaml(_p("config", "theme.yaml"))


def load_agents():
    # JAOSUA_AGENTS_FILE lets a launch use a reduced formation (e.g. a smoke test)
    # without editing the committed config. Relative paths resolve against the repo root.
    override = os.environ.get("JAOSUA_AGENTS_FILE")
    if override:
        if not os.path.isabs(override):
            override = _p(override)
        return load_yaml(override)
    return load_yaml(_p("config", "agents.yaml"))


def load_status():
    return load_yaml(_p("config", "status.yaml"))


def canonical_statuses():
    return list(load_status()["statuses"])


def _schema_status_enum(schema_name):
    with open(_p("schema", schema_name), "r", encoding="utf-8") as f:
        schema = json.load(f)
    return schema["properties"]["status"]["enum"]


def resolve_display(role_id, locale=None):
    """Return the display name for a role id in the active (or given) locale."""
    theme = load_theme()
    locale = locale or theme.get("locale", "en")
    role = theme["roles"][role_id]
    return role.get("display_%s" % locale) or role.get("display_en") or role_id


def _pane_for(theme, agent):
    role = theme["roles"][agent["role"]]
    pane = role.get("pane")
    if pane and "{n}" in pane:
        return pane.replace("{n}", str(agent.get("index", "")))
    return pane


def validate():
    """Return a list of error strings (empty == valid)."""
    errors = []

    # --- load ---
    try:
        theme = load_theme()
        agents = load_agents()["agents"]
        statuses = canonical_statuses()
    except Exception as e:  # noqa: BLE001 - surface any load failure loudly
        return ["config load failed: %s" % e]

    # --- schemas valid JSON (+ draft-07 if jsonschema available) ---
    for name in ("task.schema.json", "report.schema.json", "inbox.schema.json"):
        try:
            with open(_p("schema", name), "r", encoding="utf-8") as f:
                schema = json.load(f)
        except Exception as e:  # noqa: BLE001
            errors.append("schema %s invalid JSON: %s" % (name, e))
            continue
        try:
            import jsonschema

            jsonschema.Draft7Validator.check_schema(schema)
        except ImportError:
            pass
        except Exception as e:  # noqa: BLE001
            errors.append("schema %s not valid draft-07: %s" % (name, e))

    # --- status-enum drift guard (the §10.4 single-enum contract) ---
    for name in ("task.schema.json", "report.schema.json"):
        try:
            if _schema_status_enum(name) != statuses:
                errors.append(
                    "status enum drift: %s != config/status.yaml" % name
                )
        except Exception as e:  # noqa: BLE001
            errors.append("could not read status enum from %s: %s" % (name, e))

    # --- agents ↔ theme consistency ---
    roles = theme.get("roles", {})
    seen = set()
    for a in agents:
        aid = a.get("id")
        if not aid:
            errors.append("agent with no id: %r" % a)
            continue
        if aid in seen:
            errors.append("duplicate agent id: %s" % aid)
        seen.add(aid)

        role = a.get("role")
        if role not in roles:
            errors.append("agent %s: unknown role %r" % (aid, role))
            continue

        cli = a.get("cli")
        if cli not in V1_CLIS:
            errors.append(
                "agent %s: cli %r not supported in v1 %r" % (aid, cli, list(V1_CLIS))
            )

        if role == "staff":
            count = roles["staff"].get("count", 0)
            idx = a.get("index")
            if not isinstance(idx, int) or not (1 <= idx <= count):
                errors.append(
                    "agent %s: staff index %r out of range 1..%d" % (aid, idx, count)
                )

        if not _pane_for(theme, a):
            errors.append("agent %s: pane does not resolve" % aid)

    return errors


def main():
    errors = validate()
    if errors:
        print("CONFIG INVALID (%d error(s)):" % len(errors), file=sys.stderr)
        for e in errors:
            print("  - %s" % e, file=sys.stderr)
        sys.exit(1)
    print("config OK: theme + agents + status + schemas consistent")


if __name__ == "__main__":
    main()
