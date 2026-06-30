#!/usr/bin/env python3
"""notify_completion.py <agent>

The single, CLI-AGNOSTIC completion authority (PRD §10.5, revised). An agent of ANY
CLI (claude, codex, ...) signals completion by writing `status: done|failed` to its
report YAML via queue_write (validated + locked). This script reads that STRUCTURED
field — never any prose (the C1 fix, strengthened) — and notifies the report-sink on
the done/failed edge, deduped by (agent, task_id, status).

Why a file, not a hook: Claude Code has a Stop hook; Codex does not. The reference
made codex agents notify by hand (fragile). Reading the report YAML works uniformly
for every CLI and depends on no hook. The claude Stop hook merely calls this for
immediacy; the watcher calls it each cycle as the backstop that covers codex.

Exit 0 always (a notifier must never break its caller). Prints what it did to stderr.
"""
import os
import subprocess
import sys

import yaml

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TERMINAL = {"done", "failed"}


def _report_path(agent):
    return os.path.join(ROOT, "queue", "reports", "%s_report.yaml" % agent)


def _registry(*args):
    py = os.path.join(ROOT, ".venv", "bin", "python3")
    py = py if os.path.exists(py) else sys.executable
    out = subprocess.run([py, os.path.join(ROOT, "scripts", "registry.py"), *args],
                         capture_output=True, text=True)
    return out.stdout.strip()


def notify(agent):
    path = _report_path(agent)
    if not os.path.exists(path):
        return 0
    try:
        with open(path, encoding="utf-8") as f:
            rep = yaml.safe_load(f) or {}
    except (yaml.YAMLError, OSError) as e:
        print("notify_completion: cannot read %s (%s)" % (path, e), file=sys.stderr)
        return 0

    status = rep.get("status")
    task_id = rep.get("task_id")
    if status not in TERMINAL or not task_id:
        return 0

    # dedupe: notify a given (agent, task, status) once
    ndir = os.path.join(ROOT, "queue", ".notified")
    os.makedirs(ndir, exist_ok=True)
    stamp = os.path.join(ndir, "%s_%s_%s" % (agent, task_id, status))
    if os.path.exists(stamp):
        return 0

    sink = _registry("report-sink")
    if not sink or sink == agent:
        open(stamp, "w").close()   # stamp anyway so we don't re-check forever
        return 0

    mtype = "report_completed" if status == "done" else "error_report"
    subprocess.run(
        [os.path.join(ROOT, "scripts", "inbox_write.sh"),
         sink, "%s reports %s on %s" % (agent, status, task_id), mtype, agent],
        capture_output=True, text=True,
    )
    open(stamp, "w").close()
    print("notify_completion: %s %s/%s -> %s" % (agent, task_id, status, sink), file=sys.stderr)
    return 0


def main(argv):
    if not argv:
        print("usage: notify_completion.py <agent>", file=sys.stderr)
        return 0
    return notify(argv[0])


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
