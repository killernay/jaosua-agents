"""Phase 0 contract tests. Run: pytest -q (or `make check`)."""
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "scripts"))

import validate_config as vc  # noqa: E402


def test_config_is_valid():
    errors = vc.validate()
    assert errors == [], "config invalid:\n" + "\n".join(errors)


def test_status_enum_single_source():
    """Both schemas must mirror config/status.yaml exactly (no drift)."""
    canon = vc.canonical_statuses()
    assert vc._schema_status_enum("task.schema.json") == canon
    assert vc._schema_status_enum("report.schema.json") == canon


def test_every_agent_role_known():
    theme = vc.load_theme()
    for a in vc.load_agents()["agents"]:
        assert a["role"] in theme["roles"], a


def test_i18n_resolves_both_locales():
    """The bilingual contract: every role resolves in EN and TH."""
    theme = vc.load_theme()
    for role_id in theme["roles"]:
        assert vc.resolve_display(role_id, "en")
        assert vc.resolve_display(role_id, "th")


def test_capability_flags_present_for_human_facing():
    """ceo must be flagged human_facing so keystroke injection is suppressed (replaces the
    reference's `[ "$AGENT_ID" = "shogun" ]` name-match, landmine C4)."""
    theme = vc.load_theme()
    assert theme["roles"]["ceo"].get("is_human_facing") is True
    assert theme["roles"]["manager"].get("report_sink") is True
