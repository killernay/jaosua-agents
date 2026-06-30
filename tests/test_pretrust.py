"""pretrust.py tests — run against TEMP configs, never the real ~/.claude.json / ~/.codex."""
import importlib.util
import json
import os

_spec = importlib.util.spec_from_file_location(
    "pretrust",
    os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "scripts", "pretrust.py"),
)
pretrust = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(pretrust)


# --- claude ---
def test_claude_sets_trust_and_preserves_others(tmp_path):
    cfg = tmp_path / "claude.json"
    other = "/some/other/project"
    cfg.write_text(json.dumps({
        "topLevelSetting": "keep-me",
        "projects": {other: {"hasTrustDialogAccepted": True, "lastCost": 1.23}},
    }))
    pretrust.trust_claude("/Users/me/jaosua-agents", str(cfg))
    data = json.loads(cfg.read_text())
    p = data["projects"]["/Users/me/jaosua-agents"]
    assert p["hasTrustDialogAccepted"] is True
    assert p["hasCompletedProjectOnboarding"] is True
    assert data["topLevelSetting"] == "keep-me"
    assert data["projects"][other]["lastCost"] == 1.23


def test_claude_idempotent(tmp_path):
    cfg = tmp_path / "claude.json"
    cfg.write_text(json.dumps({"projects": {}}))
    pretrust.trust_claude("/p", str(cfg))
    first = cfg.read_text()
    pretrust.trust_claude("/p", str(cfg))
    assert cfg.read_text() == first


def test_claude_missing_is_noop(tmp_path):
    missing = str(tmp_path / "nope.json")
    pretrust.trust_claude("/p", missing)
    assert not os.path.exists(missing)


# --- codex (append-only TOML) ---
def test_codex_appends_trust_table_preserving_existing(tmp_path):
    cfg = tmp_path / "config.toml"
    cfg.write_text(
        'model = "gpt-5.5"\n[projects."/existing"]\ntrust_level = "trusted"\n'
    )
    pretrust.trust_codex("/Users/me/jaosua-agents", str(cfg))
    text = cfg.read_text()
    assert 'model = "gpt-5.5"' in text          # untouched
    assert '[projects."/existing"]' in text     # untouched
    assert '[projects."/Users/me/jaosua-agents"]' in text
    assert text.count("trust_level") == 2


def test_codex_idempotent(tmp_path):
    cfg = tmp_path / "config.toml"
    cfg.write_text('model = "x"\n')
    pretrust.trust_codex("/p", str(cfg))
    first = cfg.read_text()
    pretrust.trust_codex("/p", str(cfg))        # already present -> no change
    assert cfg.read_text() == first


def test_codex_missing_is_noop(tmp_path):
    missing = str(tmp_path / "nope.toml")
    pretrust.trust_codex("/p", missing)
    assert not os.path.exists(missing)
