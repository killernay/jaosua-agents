#!/usr/bin/env bash
# cli_adapter.sh — declarative per-CLI behavior (PRD §10.3). v1: claude + codex.
#
# The reference scattered `case "$cli"` ladders across 3 files and let an unknown
# cli silently become claude. Here every consumer reads these small functions, and
# an UNKNOWN cli fails CLOSED to codex-safe (no Ctrl-C, /new) — mitigation M7, so a
# wrong reset verb can never destroy a session. Adding CLI #3 = extend these cases.
#
# No bash-4 syntax (uses lc() from compat.sh).

_cli_adapter_dir="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
# shellcheck source=./compat.sh
. "$_cli_adapter_dir/compat.sh"

# cli_reset_cmd <cli> -> the "reset context" command. /clear EXITS Codex, so any
# non-claude (including unknown) uses /new.
cli_reset_cmd() {
  case "$(lc "$1")" in
    claude) printf '/clear\n' ;;
    codex)  printf '/new\n' ;;
    *)      printf '/new\n' ;;   # fail-closed
  esac
}

# cli_tolerates_ctrlc <cli> -> rc 0 = safe to send Ctrl-C, rc 1 = NEVER.
# Codex exits when it receives Ctrl-C while idle (mitigation M3).
cli_tolerates_ctrlc() {
  case "$(lc "$1")" in
    claude) return 0 ;;
    codex)  return 1 ;;
    *)      return 1 ;;          # fail-closed
  esac
}

# cli_model_switch <cli> -> full | same-cli | none
cli_model_switch() {
  case "$(lc "$1")" in
    claude) printf 'full\n' ;;
    codex)  printf 'same-cli\n' ;;
    *)      printf 'none\n' ;;
  esac
}

# cli_needs_suggest_dismiss <cli> -> rc 0 if the suggest UI must be dismissed
# (Codex: send 'x' then Ctrl-U) before a reset command.
cli_needs_suggest_dismiss() {
  case "$(lc "$1")" in
    codex) return 0 ;;
    *)     return 1 ;;
  esac
}

# cli_is_supported <cli> -> rc 0 if a v1 first-class CLI (claude|codex).
cli_is_supported() {
  case "$(lc "$1")" in
    claude|codex) return 0 ;;
    *)            return 1 ;;
  esac
}

# cli_launch_cmd <cli> [model] -> the shell command that starts the agent CLI.
# Unknown CLI fails safe to claude. <model> is interpolated only when non-empty.
cli_launch_cmd() {
  local model="${2:-}"
  case "$(lc "$1")" in
    claude) printf 'claude%s --dangerously-skip-permissions\n' "${model:+ --model $model}" ;;
    codex)  printf 'codex%s --search --dangerously-bypass-approvals-and-sandbox --dangerously-bypass-hook-trust --no-alt-screen\n' "${model:+ --model $model}" ;;
    *)      printf 'claude --dangerously-skip-permissions\n' ;;
  esac
}
