# Memory — Persistent Agent Context

> **Migrated from `multi-agent-shogun`.** This file is the English seed of the new
> `jaosua-agents` system. The reference repo's `memory/MEMORY.md` and
> `memory/global_context.md` were unfilled templates and its Memory-MCP graph was
> empty, so the durable content below was reconstructed from the reference
> system's hard-won operational scar tissue (CLAUDE.md, PRD §10.8 mitigation
> table, philosophy, CHANGELOG) and translated to fresh English on the new role
> scheme (`ceo` / `manager` / `advisor` / `staff1..7`, human = `thep`).

This file persists across sessions and is read by the `ceo` agent at startup.
Keep it private — it is your operating memory, not OSS sample content.

---

## How to Use: MEMORY.md vs Memory MCP

Two memory systems exist. Use them for different purposes.

| | MEMORY.md | Memory MCP (graph) |
|---|---|---|
| **Loaded** | Auto at session start | Only when you call `read_graph` |
| **Cost** | Free (already in context) | Tokens per call |
| **Format** | Plain text | Entities + Relations |
| **Best for** | Rules, settings, current state | Lessons, decisions, relationships |

Rule of thumb:
- "I need this every session" -> **MEMORY.md**
- "I need to query: what caused X / what relates to Y" -> **Memory MCP**

What belongs in MEMORY.md: your profile, stable behavioral rules for `ceo`, CLI
and agent configuration, active project references, the TODO backlog.

What belongs in Memory MCP: incidents and their root causes (entity ->
caused_by -> entity), architecture decisions with reasoning (decision ->
chosen_over -> alternative), the human's preferences by category, cross-project
lessons.

---

## Owner Profile

- Name / handle: (fill in)
- GitHub: (fill in)
- X / other: (fill in)
- Locale preference: see `config/theme.yaml` -> `language` (controls persona
  voice: Thai-only vs Thai + English translation)

## CEO Core Rules (read every session)

1. Decide *what*, never *how*. Write `cmd_XXX` commands with a north star,
   purpose, and acceptance criteria; let `manager` decompose and route.
2. Read the dashboard; never write it. The dashboard is the `manager`'s single
   writer surface.
3. Chain of command is strict: `thep` (human) -> `ceo` -> `manager` ->
   {`advisor`, `staff`}. Never bypass `manager` to command `staff` directly.
4. The only channel to the human is the dashboard. No agent messages `thep`.
5. Anything needing the human's decision goes into the dashboard's "Action
   Required" section. Always. Even if it is also recorded elsewhere.

## CLI Notes

| CLI | Reset verb | Notes |
|-----|-----------|-------|
| claude | `/clear` | Stop hook delivers the structured completion sentinel |
| codex  | `/new`   | Fail-closed default for unknown CLIs; never send `C-c` when idle |

## Agent Config

<!-- staff CLI assignments and per-role model defaults; source of truth is
     config/agents.yaml + config/theme.yaml. Mirror only stable overrides here. -->

## Project Index

<!-- Active projects and their YAML paths.
     Format: - project-name: projects/foo.yaml (brief status) -->

## TODO

<!-- Persistent backlog items that should survive every session. -->

---

## Durable Lessons (cross-session, system-wide)

These are the load-bearing rules the reference system learned the hard way. They
are invariants for `jaosua-agents`, not preferences.

1. **Completion is a structured signal, never prose.** A worker that finishes a
   task emits the sentinel `<<DONE:{task_id}>>` (or `<<ERROR:{task_id}>>`) in its
   final message **and** writes `status: done|error` to its report YAML.
   Detection keys on the sentinel and the YAML status — never on natural-language
   wording. (See incident I-2.)
2. **Self-identify before doing anything.** Every agent's first action is
   `tmux display-message -t "$TMUX_PANE" -p '#{@agent_id}'`. Do not process the
   inbox, restore memory, or start work until self-id resolves. (See incident
   I-1.)
3. **Role behavior comes from capability flags, not name matching.** Branch on
   `config/theme.yaml` flags (`is_human_facing`, `is_command_layer`, `is_worker`,
   `report_sink`), not on a literal role string. Names get renamed; flags don't.
4. **Stock macOS ships bash 3.2.** No bash-4-only syntax anywhere:
   no `${var,,}` lowercasing, no `declare -A` associative arrays, no
   `mapfile`/`readarray`. Use `tr '[:upper:]' '[:lower:]'` and `case` lookups.
   Assert the bash version at startup. (See incident I-3.)
5. **Every queue write is atomic and locked.** Task and report YAMLs use a
   universal lock with single-writer ownership. Concurrent unlocked writes
   corrupt silently. (See incident I-4 / RACE-001.)
6. **One canonical status enum:** `idle`, `assigned`, `in_progress`, `blocked`,
   `done`, `failed`, `cancelled`. Docs, schemas, and slimmers must all use the
   same vocabulary — drift leaves `blocked`/`failed` tasks unarchived forever.
7. **Redo means a new versioned task_id plus a context reset, never a re-assign.**
   To redo, write a new `task_id` (e.g. `subtask_097d` -> `subtask_097d2`) with a
   `redo_of` field and send the CLI's context-reset command (`/clear` or `/new`),
   not a `task_assigned` message. A plain re-assign hits an agent whose stale
   context thinks the task is already done. (See incident I-5.)
8. **Reports flow up one hop at a time:** `staff` -> `advisor` (QC gate) ->
   `manager` (dashboard + final acceptance). The `manager` is the report sink and
   sole dashboard writer. No worker reports straight to `ceo` or `thep`.
9. **`manager` is a traffic controller, not a worker.** It decomposes, routes,
   tracks, and decides final acceptance; it delegates execution to `staff` and
   review/RCA to `advisor`. It runs work itself only when whole-system authority,
   secrets, or a single final gate genuinely require it — and notes why.
10. **Idle agents cost nothing; keep delivery event-driven.** Wake-ups are file
    events (inotify on Linux, fswatch on macOS) plus a short `inbox{N}` nudge.
    Message content never travels through the nudge — the agent reads its own
    inbox file.

---

## Incident Log

Each incident lists the failure, the root cause, and the standing mitigation.
Mitigation IDs (M1–M11) match the PRD §10.8 parity contract.

### I-1 — Agent misidentification (2026-02-13)

- **Failure:** the `manager` agent skipped the self-id step, misread its own role
  as a `staff` worker, and executed another agent's task.
- **Root cause:** inbox nudge arrived before self-identification; the agent began
  processing it without first resolving `@agent_id`.
- **Mitigation:** self-id (`@agent_id`) is the mandatory first action; ignore any
  `inbox{N}` nudge until self-id -> memory -> instructions are loaded. (Lesson 2.)

### I-2 — Completion detection by prose grep (the marquee landmine)

- **Failure:** the reference stop hook grepped specific Japanese completion
  sentences to decide a task was done and notify the manager. Any wording that
  didn't match — including the entire Thai translation — matched nothing, so the
  manager was never notified and the workflow stalled silently.
- **Root cause:** a structured control signal was encoded as natural-language
  prose, coupling infrastructure to persona text.
- **Mitigation:** structured sentinel `<<DONE:{task_id}>>` / `<<ERROR:{task_id}>>`
  + `status:` in the report YAML. Zero prose-greps anywhere in the completion
  path. (Lesson 1; mitigation M5-adjacent.)

### I-3 — bash 3.2 portability landmine

- **Failure:** bash-4-only syntax (`${var,,}`, `declare -A`) ran fine on Linux
  but failed on stock macOS bash 3.2; `get_cli_type` then degraded every agent to
  the claude adapter with `Invalid CLI type ''`.
- **Root cause:** assuming bash >= 4 on the developer's machine.
- **Mitigation:** no bash-4 syntax; startup bash-version assert; `tr` for casing
  and `case` for lookups; `get_cli_type` fail-closes to a codex-safe default on
  unknown input. (Lesson 4; mitigations M7, M9-adjacent.)

### I-4 — RACE-001: unlocked concurrent queue writes

- **Failure:** task/report YAMLs were written with no lock; two concurrent
  writers corrupted the file silently.
- **Root cause:** no write serialization on shared queue files.
- **Mitigation:** atomic write + universal lock + single-writer ownership.
  (Lesson 5; mitigation M9.)

### I-5 — Stale-context redo race

- **Failure:** re-assigning a task with `task_assigned` reached an agent whose
  context still believed the task was complete, so it did nothing.
- **Root cause:** redo without a context reset.
- **Mitigation:** new versioned `task_id` + `redo_of` + context-reset command
  (never `task_assigned`). (Lesson 7; mitigation M4.)

### Standing delivery / recovery mitigations (M1–M11 parity contract)

Carried forward from the reference system; each must ship with a regression test
that reproduces the original failure.

- **M1** — idle flag is cleared on nudge, else a false-busy state deadlocks the
  agent into permanent nudge-skip.
- **M2** — an inotify rc=1 (inode replaced by atomic rename) is treated as an
  event, else new mail is hidden and the agent is never woken.
- **M3** — never send `C-c` to codex when idle (it exits codex); dismiss its
  suggest-UI instead.
- **M6** — auto-recovery dedup + cancelled/idle guard, else recovery double-fires
  and revives cancelled tasks.
- **M8** — busy-guard + 5-minute `/clear` cooldown, else nudge-during-clear races
  and `/clear` storms.
- **M10** — 3-phase escalation ladder for an unresponsive agent:
  0–2 min standard nudge; 2–4 min recovery nudge (escape/recovery for CLIs that
  need it; plain nudge for claude/codex); 4 min+ a `/clear` reset, at most once
  per 5 minutes.
- **M11** — 30s loop timeout + inbox-on-Linux-FS symlink for WSL2, else the
  `/mnt/c` inotify gap drops events.

---

## Architecture Decisions (why it is built this way)

- **Hierarchy (`ceo` -> `manager` -> `staff`/`advisor`):** instant delegation,
  parallel execution, single responsibility per role, fault isolation, and a
  single upward reporting channel so the human sees one organized view.
- **File-based mailbox + flock:** state survives restarts; event-driven wake-ups
  cost nothing while idle; humans can read inbox YAML directly to debug; the lock
  prevents concurrent-write corruption; a successful write guarantees delivery.
- **Single dashboard writer (`manager`):** avoids write conflicts, aggregates all
  reports in one place, enforces one quality gate, and never interrupts the
  human's input.
- **Theme registry as single source of truth for role taxonomy:** the reference
  system re-encoded the role list in ~8 places, inviting drift. One registry,
  capability flags, names as data.
