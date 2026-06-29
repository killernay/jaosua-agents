"""pretrust.py tests — runs against a TEMP config, never the real ~/.claude.json."""
import importlib.util
import json
import os
import tempfile

_spec = importlib.util.spec_from_file_location(
    "pretrust",
    os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "scripts", "pretrust.py"),
)
pretrust = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(pretrust)


def _run(tmp_config, project):
    pretrust.CONFIG = tmp_config
    return pretrust.main([project])


def test_sets_trust_keys_and_preserves_others(tmp_path):
    cfg = tmp_path / "claude.json"
    other = "/some/other/project"
    cfg.write_text(json.dumps({
        "topLevelSetting": "keep-me",
        "projects": {other: {"hasTrustDialogAccepted": True, "lastCost": 1.23}},
    }))
    rc = _run(str(cfg), "/Users/me/jaosua-agents")
    assert rc == 0
    data = json.loads(cfg.read_text())
    # our project trusted
    p = data["projects"]["/Users/me/jaosua-agents"]
    assert p["hasTrustDialogAccepted"] is True
    assert p["hasCompletedProjectOnboarding"] is True
    # everything else untouched
    assert data["topLevelSetting"] == "keep-me"
    assert data["projects"][other]["lastCost"] == 1.23


def test_idempotent(tmp_path):
    cfg = tmp_path / "claude.json"
    cfg.write_text(json.dumps({"projects": {}}))
    assert _run(str(cfg), "/p") == 0
    first = cfg.read_text()
    assert _run(str(cfg), "/p") == 0   # second run: already trusted
    assert cfg.read_text() == first


def test_missing_config_is_noop(tmp_path):
    missing = str(tmp_path / "nope.json")
    assert _run(missing, "/p") == 0     # exits 0, launcher proceeds
    assert not os.path.exists(missing)  # does not create it
