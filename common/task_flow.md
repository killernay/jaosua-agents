# Task Flow

Shared by every agent. This file defines the task lifecycle, the command queue,
the redo protocol, batch discipline, and the report chain. Status values come
from one source — `config/status.yaml` — and nothing else is valid.

Chain of command: `thep` (human) → `ceo` → `manager` → {`advisor`, `staff1..7`}.
The human is reached only through the dashboard. No agent contacts `thep`
directly.

---

## 1. The flow, end to end

```
thep:    gives a command
ceo:     writes a command entry to queue/ceo_to_manager.yaml -> cmd_new -> manager
manager: acknowledges, decomposes into tasks, writes task YAML -> task_assigned -> staff
staff:   executes, writes report YAML + status + sentinel -> report_received -> advisor
advisor: quality-checks -> report_completed (or error_report) -> manager
manager: consolidates, updates dashboard.md
ceo:     reads dashboard.md (never writes it)
```

The **command queue** is `queue/ceo_to_manager.yaml`. It is the parent of every
task: each task carries a `parent_cmd` pointing back to a command id (`cmd_001`).

---

## 2. Canonical status enum (the only valid values)

Defined once in `config/status.yaml` and validated on every write. Do not invent
others.

| status | meaning | class |
|--------|---------|-------|
| `idle` | no work assigned (the resting stub; `task_id: null`) | neither |
| `assigned` | owned, not yet started | active |
| `in_progress` | actively being worked | active |
| `blocked` | waiting on a dependency (`blocked_by` non-empty) | active |
| `done` | completed successfully | terminal |
| `failed` | completed with an error | terminal |
| `cancelled` | withdrawn before completion | terminal |

The reference system had three disagreeing status vocabularies, so `blocked` and
`failed` items were never archived. Here there is exactly one list. A value
outside it is a validation failure, not a quirk to tolerate.

---

## 3. Task lifecycle

```
idle ──assign──> assigned ──start──> in_progress ──finish──> done
                    │                                  └─────> failed
                    └──(has unmet deps)──> blocked ──(deps clear)──> assigned
```

- A task with a non-empty `blocked_by` list **must** be `blocked`; it must not be
  started. The `manager` flips it to `assigned` once every dependency reaches a
  terminal state, then sends `task_assigned`.
- A worker moves its own task `assigned → in_progress → done|failed` and writes
  the matching report. Workers write **only** their own task and report files.
- `idle` is the empty/reset state, valid only when `task_id: null` (a clean
  startup stub). It is not a thing a real task "becomes."

### Command queue lifecycle

Entries in `queue/ceo_to_manager.yaml` move `assigned → in_progress → done`
(or `cancelled`). The `manager` acknowledges fast: the moment it picks up a new
command it sets that command `in_progress`, so escalation logic never sees
"nobody is working." Acceptance criteria are fixed once set — do not move the
goalposts; mark `done` only when every criterion is met.

### Archive rule

The active command file holds only non-terminal entries. When a command reaches
`done`, `failed`, or `cancelled`, the `manager` moves the whole entry to the
archive file. A terminal task slot is reset to its `idle` stub. Terminal items
are read-only history — never reopen one; issue a new command or a redo task.

---

## 4. Redo protocol (never reuse `task_assigned`)

When the `advisor` or `manager` decides a finished task must be redone, the old
context is poison: the worker still "remembers" finishing it. So a redo is a
fresh start, not a re-poke.

1. Write a **new, versioned** `task_id` — e.g. `subtask_097d → subtask_097d2` —
   and set `redo_of: subtask_097d` on it.
2. Send a `clear_command` message (**not** `task_assigned`). The watcher delivers
   the CLI-appropriate context reset (`/clear` for Claude, `/new` for Codex).
3. The worker's context is wiped; it recovers via its session-start procedure,
   reads the new task YAML by its new id, and starts clean.

Reusing `task_assigned` for a redo is forbidden: the worker would wake with stale
context, see a task it believes is already `done`, and do nothing. The context
reset is what eliminates that race.

---

## 5. Report chain (staff → advisor → manager)

| from → to | how | why |
|-----------|-----|-----|
| staff → advisor | report YAML + `inbox_write` (`report_received`) | the advisor is the QC gate |
| advisor → manager | `inbox_write` (`report_completed` / `error_report`) | the manager is the `report_sink` |
| manager → ceo / thep | dashboard.md update only | **never** inbox the human-facing pane — it would interrupt the human |

Destinations are read from the registry (`reports_to`, `report_sink`), not
hardcoded. The completion signal itself is the structured sentinel plus the
`status` field (see `protocol.md` §5) — the inbox message is the routing, the
sentinel/field is the proof.

On every wake-up, the `manager` and `advisor` scan **all** report files
(`queue/reports/*_report.yaml`), not just the one that pinged them. Inbox
messages can arrive late; the report files are already on disk and act as a
safety net against a lost notification.

---

## 6. Event-driven, never polling

Agents cannot "wait." A prompt-wait is a stop. So after you dispatch work, stop
and let the wake-up bring you back.

- **Forbidden:** `sleep` in the foreground, polling loops, `tmux capture-pane`
  to watch another agent. A blocked command-layer agent halts everyone beneath
  it.
- **Correct:** dispatch all subtasks, then end your turn. The watcher wakes you
  via `inbox{N}` when a report lands. On wake, scan all relevant files, assess,
  act.

```
dispatch subtasks -> inbox_write -> STOP (end turn)
   -> worker finishes -> inbox_write -> you are nudged -> scan reports -> act
```

---

## 7. Batch-processing discipline (large jobs)

For any large job (roughly 30+ items that each need a web search, API call, or
generation), a flawed approach repeated across every batch wastes effort N times
over. Gate it:

1. **Strategy first.** Draft the approach; have the `advisor` review feasibility,
   cost, and failure modes; fold in the feedback.
2. **Run batch 1 only**, then quality-check it before going wider.
3. **If batch 1 fails QC:** stop, find the root cause, fix the instructions,
   verify the data state (counts, integrity; revert corruption), then re-run
   batch 1. Do not proceed on a broken approach.
4. **If batch 1 passes:** run the remaining batches.
5. **Final QC** over everything, then move on.

Rules: never skip the batch-1 gate; cap a batch at ~30 items and reset context
between batches; every batch task must carry a detection pattern so a restart can
auto-skip already-processed items; every task must carry its own quality rules
(no fabrication, cite sources where required, define the fallback for unknown
items).

---

## 8. Timestamps

Always use the `date` command; never guess a time. Use one tz-aware ISO-8601
form for YAML:

```bash
date "+%Y-%m-%dT%H:%M:%S%z"   # YAML fields
```
