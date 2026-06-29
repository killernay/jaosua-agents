#!/usr/bin/env python3
"""dashboard.py — render the queue into dashboard.md (PRD §10, "Dashboard model").

The dashboard is a SECONDARY, derived view (the manager owns it); queue/ is the
authoritative source of truth. This renderer reads queue/ READ-ONLY and writes
dashboard.md atomically. It never mutates queue state.

Identity/role/display come ONLY from the registry (registry.py / validate_config —
the single source of truth, imported in-process here rather than shelled out 22×).
We never branch on an id string (no `== "manager"`, no `startswith("staff")`):
every agent is treated uniformly, classified purely by its queue status fields.

Sections rendered:
  * Action Required (🚨) — report.status == failed, a found skill_candidate, or a
    purpose_gap. These are the items needing a human/manager decision.
  * In Progress        — task.status in {assigned, in_progress, blocked}.
  * Done Today         — report.status == done with a today-dated timestamp.
  * Idle               — everything else (the resting state).

Output: $JAOSUA_DASHBOARD_FILE or <repo>/dashboard.md (what dashboard_viewer.py serves).
"""
import datetime
import os
import sys

# scripts/ is sys.path[0] when run as `python scripts/dashboard.py`, so these
# resolve. registry + validate_config ARE the registry (the SoT for identity).
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import registry  # noqa: E402  (role_of)
from validate_config import load_agents, load_theme, load_yaml, resolve_display  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

ACTIVE_TASK_STATUSES = ("assigned", "in_progress", "blocked")


def _read_queue_file(path):
    """Read a queue YAML, READ-ONLY.

    Missing file -> {} (a legitimate not-yet-created idle state). A present but
    UNPARSEABLE file is NOT swallowed: safe_load raises and we fail loud (the
    conventions forbid hiding a parse error behind a default).
    """
    if not os.path.exists(path):
        return {}
    return load_yaml(path) or {}


def _today():
    return datetime.date.today().isoformat()


def _is_today(timestamp):
    # Timestamps are ISO-8601 (tz-aware); the date is the first 10 chars.
    return isinstance(timestamp, str) and timestamp[:10] == _today()


def _display(agent_id):
    # locale-aware display name via the registry (default locale from theme.yaml).
    return resolve_display(registry.role_of(agent_id), None)


def collect():
    """Walk every registered agent, read its task + report, classify. Pure read."""
    agents = load_agents()["agents"]
    action_required = []
    in_progress = []
    done_today = []
    idle = []

    for a in agents:
        aid = a["id"]
        disp = _display(aid)
        task = _read_queue_file(os.path.join(ROOT, "queue", "tasks", "%s.yaml" % aid))
        report = _read_queue_file(
            os.path.join(ROOT, "queue", "reports", "%s_report.yaml" % aid)
        )

        task_status = task.get("status") or "idle"
        report_status = report.get("status") or "idle"

        # --- Action Required (needs a decision) ---
        if report_status == "failed":
            action_required.append(
                "🚨 **%s** (`%s`) reported FAILED on `%s`"
                % (disp, aid, report.get("task_id"))
            )
        sc = report.get("skill_candidate")
        if isinstance(sc, dict) and sc.get("found"):
            action_required.append(
                "🚨 **%s** (`%s`) proposes a skill: **%s** — %s"
                % (disp, aid, sc.get("name"), sc.get("reason"))
            )
        if report.get("purpose_gap"):
            action_required.append(
                "🚨 **%s** (`%s`) flagged a purpose gap: %s"
                % (disp, aid, report.get("purpose_gap"))
            )

        # --- In Progress (active task slot) ---
        if task_status in ACTIVE_TASK_STATUSES:
            extra = ""
            if task_status == "blocked" and task.get("blocked_by"):
                extra = " — blocked by %s" % ", ".join(
                    "`%s`" % b for b in task["blocked_by"]
                )
            desc = task.get("description")
            in_progress.append(
                "- **%s** (`%s`): `%s` _[%s]_%s%s"
                % (
                    disp,
                    aid,
                    task.get("task_id"),
                    task_status,
                    (" — %s" % desc) if desc else "",
                    extra,
                )
            )
        elif report_status == "done" and _is_today(report.get("timestamp")):
            # --- Done Today (task slot reset to idle, report holds the record) ---
            summary = ""
            res = report.get("result")
            if isinstance(res, dict) and res.get("summary"):
                summary = " — %s" % res["summary"]
            done_today.append(
                "- **%s** (`%s`): `%s`%s"
                % (disp, aid, report.get("task_id"), summary)
            )
        else:
            # --- Idle ---
            idle.append("- **%s** (`%s`)" % (disp, aid))

    return action_required, in_progress, done_today, idle


def _section(title, items, empty="_(none)_"):
    body = "\n".join(items) if items else empty
    return "## %s\n\n%s\n" % (title, body)


def render():
    action_required, in_progress, done_today, idle = collect()
    theme = load_theme()
    now = datetime.datetime.now().astimezone().isoformat(timespec="seconds")

    parts = [
        "# Dashboard",
        "",
        "_Derived view of `queue/` — the queue is authoritative. Generated %s (locale: %s)._"
        % (now, theme.get("locale", "en")),
        "",
    ]

    # Action Required leads — it is what a human scans for first. The 🚨 heading
    # is the signal the reference uses to trigger a push notification.
    ar_body = "\n".join(action_required) if action_required else "_(none)_"
    parts.append("## 🚨 ACTION REQUIRED\n\n%s\n" % ar_body)
    parts.append(_section("In Progress", in_progress))
    parts.append(_section("Done Today", done_today))
    parts.append(_section("Idle", idle))

    return "\n".join(parts).rstrip() + "\n"


def write(text, out_path):
    # Atomic: tmp on the SAME filesystem (beside the target), then os.replace.
    tmp = os.path.join(os.path.dirname(out_path) or ".", ".dashboard.md.tmp")
    with open(tmp, "w", encoding="utf-8") as f:
        f.write(text)
    os.replace(tmp, out_path)


def main():
    out_path = os.environ.get("JAOSUA_DASHBOARD_FILE") or os.path.join(ROOT, "dashboard.md")
    write(render(), out_path)
    print("dashboard written: %s" % out_path)


if __name__ == "__main__":
    main()
