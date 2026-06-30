# Phase 8 — Real End-to-End Run (record)

Date: 2026-06-30. A live, autonomous, **cross-CLI** delegation run with four real
agents, proving the chain the mock tests cannot. This file is the durable record;
the working files it produced (ROLES_NOTE.md, CLI_NOTE.md, dashboard.md, queue/*)
were test artifacts and were removed after capture.

## Formation
`config/agents_chain.yaml` — ceo (claude/opus), manager (claude/sonnet),
staff1 (claude/sonnet), staff2 (**codex**). Launched with `start.sh --go`; a watcher
per agent.

## The task (given to the ceo as the boss `thep`)
> Create two short docs at repo root: ROLES_NOTE.md (a paragraph per agent role) and
> CLI_NOTE.md (the two CLIs + each reset command). Decompose and delegate; don't do
> the work yourself.

## What actually happened (every hop, real agents)
1. **ceo (Opus)** wrote `cmd_001` to `queue/ceo_to_manager.yaml` with `north_star`,
   `purpose`, and four `acceptance_criteria` — deciding *what*, never *how* — then
   notified the manager (`cmd_new`). It did not touch the work itself.
2. **manager (Sonnet)** was nudged, read the command, and decomposed it into two
   subtasks, assigning them **cross-CLI**:
   - `subtask_001` → staff1 (claude) → `ROLES_NOTE.md`
   - `subtask_002` → staff2 (**codex**) → `CLI_NOTE.md`
3. **staff1 (claude)** created ROLES_NOTE.md (accurate, sourced from
   `config/theme.yaml`), wrote its report `status: done`, and the Stop hook +
   watcher notified the manager (`report_completed`).
4. **staff2 (codex)** created CLI_NOTE.md (claude=`/clear`, codex=`/new`), wrote its
   report `status: done`. **Codex has no Stop hook** — the watcher's CLI-agnostic
   completion backstop (`notify_completion.py`, reading the report YAML) notified the
   manager (`report_completed`). This is the answer to "why was codex not tested?":
   it is now proven live, not just in the mock.
5. **manager** aggregated both reports, **archived `cmd_001`** ("Queue empty"), and
   wrote **`dashboard.md`** (the Phase 7 peripheral, used by a real manager).

## What this proves (beyond the mocks)
- The full multi-hop delegation chain: `thep → ceo → manager → {staff1, staff2} → manager`.
- The `inboxN` nudge → agent reads its inbox → acts link, with real LLMs.
- **CLI-agnostic completion**: both a claude leg and a codex leg notified the sink
  through the same structured `status: done` path; codex needed no Stop hook.
- The capability-flag design holds live: the ceo (human-facing) was never injected
  with keystrokes; report routing resolved via the registry, not name-matching.

## Integration gaps the run surfaced (launcher polish, tracked)
- **Codex first-run prompts** block the agent: an "Update available?" prompt and a
  `~/.codex/hooks.json` hook-review ("Press t to trust"). `pretrust.py` handles the
  trust-folder dialog for both CLIs but not these. The launcher should pre-handle
  the codex update + hook-review prompts (analogous to the claude trust pre-accept).
- A user PostToolUse hook (`workmux set-window-status`) exited 127 (not on PATH) —
  noise, non-fatal, but it cluttered the codex pane.
- Codex initially interpreted `inboxN` by searching the filesystem before reading
  `queue/inbox/staff2.yaml`; it converged, but the codex bootstrap (AGENTS.md) could
  state the nudge protocol more forcefully so codex reads its inbox directly.

## Teardown
Graceful: CLI exit + shell exit per pane; sessions `ceo`/`office` closed; all four
watchers self-terminated when their panes vanished (the M12 fix, confirmed live —
no orphans). No `kill`/`kill-session` used. Other tmux sessions untouched.
