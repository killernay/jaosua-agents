#!/usr/bin/env bash
# Instruction-generation tests (PRD §10.6). Proves: single-source compose, byte-stable
# regeneration, the Claude/Codex bodies do NOT drift (only the cli note differs), and
# the locale switch swaps the persona. Restores the default-locale build at the end.
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$([ -x "$ROOT/.venv/bin/python3" ] && echo "$ROOT/.venv/bin/python3" || echo python3)"
cd "$ROOT"
fail=0
ok()  { printf '  ok: %s\n' "$1"; }
bad() { printf '  FAIL: %s\n' "$1" >&2; fail=1; }
eqn() { if [ "$1" = "$2" ]; then ok "$3"; else printf '  FAIL: %s (got %s want %s)\n' "$3" "$1" "$2" >&2; fail=1; fi; }
thai() { "$PY" - "$1" <<'PYEOF'
import sys
print(sum(1 for ln in open(sys.argv[1], encoding="utf-8") if any("฀" <= c <= "๿" for c in ln)))
PYEOF
}

echo "== build + sync gate =="
"$PY" scripts/build_instructions.py >/dev/null
"$PY" scripts/build_instructions.py --check >/dev/null; eqn "$?" "0" "generated files in sync with source"
eqn "$(ls generated/*.md | wc -l | tr -d ' ')" "8" "8 generated (2 cli x 4 roles)"
[ -f CLAUDE.md ] && ok "CLAUDE.md bootstrap present" || bad "CLAUDE.md missing"
[ -f AGENTS.md ] && ok "AGENTS.md bootstrap present" || bad "AGENTS.md missing"

echo "== anti-drift: shared body identical across CLIs; only the cli note differs =="
# body = '## Persona' up to (excluding) the differing '## CLI:' note
body() { awk '/^## Persona/{f=1} /^## CLI:/{f=0} f' "$1"; }
if diff -q <(body generated/claude-ceo.md) <(body generated/codex-ceo.md) >/dev/null; then
  ok "claude-ceo and codex-ceo share a byte-identical persona+common body"
else
  bad "claude/codex bodies drifted (the reference's 724-1252 line bug)"
fi
grep -qF '/clear' generated/claude-ceo.md && ok "claude note = /clear" || bad "claude note wrong"
grep -qF '/new'   generated/codex-ceo.md  && ok "codex note = /new"   || bad "codex note wrong"

echo "== locale switch swaps the persona =="
"$PY" scripts/build_instructions.py --locale th >/dev/null; TH="$(thai generated/claude-ceo.md)"
"$PY" scripts/build_instructions.py --locale en >/dev/null; EN="$(thai generated/claude-ceo.md)"
if [ "$TH" -ge 10 ] && [ "$EN" -le 3 ]; then ok "th persona has Thai ($TH lines), en does not ($EN)"; else bad "locale switch ineffective (th=$TH en=$EN)"; fi

# restore the committed default-locale build
"$PY" scripts/build_instructions.py >/dev/null
ok "restored default-locale build"

if [ "$fail" -eq 0 ]; then echo "== instructions OK =="; else echo "== instructions FAILED =="; fi
exit "$fail"
