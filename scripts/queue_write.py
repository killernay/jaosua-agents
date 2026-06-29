#!/usr/bin/env python3
"""queue_write.py — schema-validated, locked, lifecycle-checked writes to queue/ (PRD §10.4).

The reference wrote task/report YAML ad-hoc: no schema, no lock, three disagreeing
status vocabularies. This module is the single safe write path for task & report
state — it closes RACE-001 for ALL queue files (not just the mailbox), validates
every write against schema/*.json, and rejects illegal status transitions.

CLI:
  queue_write.py task   <agent> key=val [key=val ...]
  queue_write.py report <agent> key=val [key=val ...]
Values: bare ints/floats/bools/null are coerced; everything else stays a string.
On a status change, the transition is checked against config/status.yaml's lifecycle.
Exits non-zero (fail loud) on schema or transition violation.

Importable: write_task(agent, **fields), write_report(agent, **fields),
valid_transition(old, new), validate_doc(kind, doc).
"""
import os
import sys
import tempfile
import time

import yaml

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def _p(*parts):
    return os.path.join(ROOT, *parts)


# --- status lifecycle (single source of truth = config/status.yaml) ---
def _status_cfg():
    with open(_p("config", "status.yaml"), encoding="utf-8") as f:
        return yaml.safe_load(f)


# Allowed transitions. idle is the reset state; terminal states may be re-opened only
# via a redo (which goes through assigned again). Kept deliberately small + explicit.
_TRANSITIONS = {
    "idle": {"assigned", "idle"},
    "assigned": {"in_progress", "blocked", "done", "failed", "cancelled", "assigned"},
    "in_progress": {"done", "failed", "blocked", "cancelled", "in_progress"},
    "blocked": {"assigned", "in_progress", "cancelled", "blocked"},
    "done": {"idle", "assigned"},        # re-open only via redo/reset
    "failed": {"idle", "assigned"},
    "cancelled": {"idle", "assigned"},
}


def valid_transition(old, new):
    if old is None or old == "":
        return True  # first write
    if old not in _TRANSITIONS:
        return False
    return new in _TRANSITIONS[old]


# --- schema validation ---
def _schema(name):
    import json
    with open(_p("schema", name), encoding="utf-8") as f:
        return json.load(f)


def validate_doc(kind, doc):
    """Return a list of error strings ([] == valid). Uses jsonschema if present,
    else a minimal required-keys + status-enum fallback so it still fails loud."""
    name = {"task": "task.schema.json", "report": "report.schema.json"}[kind]
    schema = _schema(name)
    try:
        import jsonschema
        v = jsonschema.Draft7Validator(schema)
        return ["%s: %s" % (list(e.path), e.message) for e in v.iter_errors(doc)]
    except ImportError:
        errs = []
        for req in schema.get("required", []):
            if req not in doc:
                errs.append("missing required field: %s" % req)
        st = doc.get("status")
        if st is not None and st not in _status_cfg()["statuses"]:
            errs.append("invalid status: %r" % st)
        return errs


def _coerce(val):
    low = val.lower()
    if low in ("null", "none", "~"):
        return None
    if low == "true":
        return True
    if low == "false":
        return False
    try:
        return int(val)
    except ValueError:
        pass
    try:
        return float(val)
    except ValueError:
        pass
    return val


# --- locked atomic write (same two-layer pattern as inbox_write.sh) ---
def _locked_write(path, mutate):
    """mutate(doc)->doc, executed under a per-file lock, written atomically."""
    lockdir = path + ".lock.d"
    for _ in range(50):
        try:
            os.mkdir(lockdir)
            break
        except FileExistsError:
            time.sleep(0.1)
    else:
        raise SystemExit("queue_write: lock timeout for %s" % path)
    try:
        doc = {}
        if os.path.exists(path):
            with open(path, encoding="utf-8") as f:
                doc = yaml.safe_load(f) or {}
        doc = mutate(doc)
        fd, tmp = tempfile.mkstemp(dir=os.path.dirname(path), suffix=".tmp")
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            yaml.safe_dump(doc, f, sort_keys=False, allow_unicode=True)
        os.replace(tmp, path)
        return doc
    finally:
        os.rmdir(lockdir)


def _now():
    return time.strftime("%Y-%m-%dT%H:%M:%S%z")


def _write(kind, agent, fields):
    if kind == "task":
        path = _p("queue", "tasks", "%s.yaml" % agent)
    else:
        path = _p("queue", "reports", "%s_report.yaml" % agent)
        fields.setdefault("agent_id", agent)
    fields.setdefault("timestamp", _now())

    def mutate(doc):
        old_status = doc.get("status")
        new = dict(doc)
        new.update(fields)
        # Lifecycle transitions are enforced on the TASK (the authoritative state
        # machine). A report is a snapshot the agent writes of its latest result
        # (e.g. idle->done in one work cycle), so only its status ENUM is checked,
        # not the transition graph.
        if kind == "task" and "status" in fields and not valid_transition(old_status, fields["status"]):
            raise SystemExit("queue_write: illegal transition %r -> %r for %s"
                             % (old_status, fields["status"], agent))
        errs = validate_doc(kind, new)
        if errs:
            raise SystemExit("queue_write: %s schema invalid for %s:\n  - %s"
                             % (kind, agent, "\n  - ".join(errs)))
        return new

    return _locked_write(path, mutate)


def write_task(agent, **fields):
    return _write("task", agent, fields)


def write_report(agent, **fields):
    return _write("report", agent, fields)


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return 2
    kind, agent = argv[0], argv[1]
    if kind not in ("task", "report"):
        print("queue_write: kind must be task|report", file=sys.stderr)
        return 2
    fields = {}
    for pair in argv[2:]:
        if "=" not in pair:
            print("queue_write: expected key=val, got %r" % pair, file=sys.stderr)
            return 2
        k, v = pair.split("=", 1)
        fields[k] = _coerce(v)
    _write(kind, agent, fields)
    print("queue_write: %s %s ok" % (kind, agent))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
