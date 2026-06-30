# PRD — `jaosua-agents`
### Multi-Agent "เจ้าสัว / Tycoon" Orchestration System
*A 100% rewrite of `multi-agent-shogun`, reverse-engineered from the working code, re-themed corporate-Thai, theme-decoupled, portable, and international.*

- **Repo:** `jaosua-agents` (new, fresh `git init`, no shared history with the reference repo)
- **Audience:** international — code + docs in **English**; persona/display **bilingual EN/TH** via a `locale` switch
- **Status:** DRAFT v0.1 — architecture proposed, reverse-engineered specs in `docs/reference/`
- **Reference codebase:** `~/Desktop/multi-agent-shogun` (~8.7k LOC, kept intact as the spec source)
- **Date:** 2026-06-29

---

## 0. Decision log (why a rewrite, not a rename)

- Options weighed: (a) in-place full rename, (b) hybrid display-only translation, (c) **100% rewrite from a PRD using the old code as reference spec** ← chosen by owner.
- Owner drivers (all selected): can't read/maintain the Japanese; wants to own/understand the system; sees real architecture weaknesses; wants a clean separate repo. Original owner inactive ~3 weeks → fork as our own.
- **De-risking principle (non-negotiable):** this is NOT greenfield-from-imagination. Every behavior and every hard-won bug-fix is reverse-engineered out of the working code into `docs/reference/01..05` first, so the "scar tissue" (race mitigations, escalation timing, CLI quirks) survives the rewrite. We reuse the *design*, not the *Japanese*.

---

## 1. Vision

One human ("เทพ / the boss") commands a hierarchy of AI agents — a **CEO** orchestrator, a **Manager** that delegates, an **Advisor** that strategizes & QCs, and **7 Staff** workers — running in tmux, communicating over a file-based mailbox/queue. **Functionally equivalent to `multi-agent-shogun`, but Thai-native, English-maintainable, theme-decoupled, schema-validated, portable (macOS + Linux), and internationally usable.**

---

## 2. Theme & role mapping (corporate / เจ้าสัว)

| Reference (ja) | ascii id (NEW) | display_th | display_en | Role | Default model |
|---|---|---|---|---|---|
| 殿 Lord | **thep** | เทพ / เจ้าของ | Boss / Owner | Human boss — untouchable, gives orders, no agent_id/pane | — |
| 将軍 Shogun | **ceo** | ซีอีโอ | CEO | Top AI orchestrator; reads dashboard; decides *what* not *how*; no grunt work | Opus |
| 家老 Karo | **manager** | ผู้จัดการ | Manager | Traffic-control; ACK/decompose/assign/route; sole dashboard owner; no execution/QC | Sonnet (thinking) |
| 軍師 Gunshi | **advisor** | ที่ปรึกษา / กุนซือ | Advisor | Strategy + QC gate + root-cause analysis; thinker not doer | Opus |
| 足軽 Ashigaru ×7 | **staff1..7** | พนักงาน | Staff | Front-line execution; report → advisor; numbered suffix is semantic | Sonnet |

**i18n contract (G6):** ascii ids are the only identifiers in code. Display names live in `config/theme.yaml` with `display_th` + `display_en`, selected by a single `locale: en|th`. A non-Thai user runs the whole system in English. The corporate hierarchy (CEO→Manager→Advisor→Staff) is internationally legible by design.

### Thai content-safety constraints (HARD — never violate)
- Satirize ONLY corporate/fictional roles. NEVER monarchy/royalty/ราชาศัพท์ (Article 112 risk).
- NEVER "จอมทัพ/จอมทัพไทย" (= the King per constitution).
- NEVER reference real people / companies / parties / clans / logos.
- "เทพ/lnw" = gamer slang for "god-tier skill," NOT religious/royal.

---

## 3. Goals

- **G1.** Reproduce the runtime behavior of `multi-agent-shogun` (delivery, queue/state, escalation, redo, dashboard, multi-CLI, instruction generation, startup topology).
- **G2.** **Theme = pure data layer.** Role names/persona live in config/data; ZERO logic greps a theme or language string. Swapping names never touches code.
- **G3.** **Portable.** Runs on macOS (bash 3.2 default) and Linux with no bash-4-only syntax landmines (`${var,,}`, `declare -A`) and no "env bash must find bash 5" trap.
- **G4.** **Structured signals over string-matching.** Task-complete / status / errors are explicit fields or sentinels, never a grep of human prose (Japanese or Thai).
- **G5.** **Maintainable.** English code+comments; schema-validated YAML; a real test suite; one source of truth per concept.
- **G6.** **International-ready.** Bilingual EN/TH persona/display behind one `locale` switch; English ascii role ids; English docs.

## 4. Non-goals (v1)

- Not changing the fundamental approach — still **tmux + bash/python + file-based mailbox/queue** ("ทำงานคล้ายเดิม").
- **v1 supports `claude` + `codex` only** (owner's machine); the other 5 CLIs are post-v1 descriptor data, not v1 scope.
- Not porting the Android app or peripheral `skills/` in v1 (later phases).
- Not multi-host / cloud orchestration (single machine, as today).
- Not faithfully re-implementing dead/aspirational config (e.g. `cli.validation`) — see §8.

---

## 5. The two-layer model (the core mental model)

Every theme string in the reference falls into exactly one bucket. The rewrite handles each differently:

- **(A) DISPLAY** — Japanese/persona text shown to humans (banners, logs, labels, dashboard headers, personas). → Becomes bilingual EN/TH **data** in `config/theme.yaml` + `personas/`. Freely translatable.
- **(B) IDENTIFIER** — ascii names used as agent_id / filename / tmux session / dict key / path (`shogun`, `karo`, `ashigaru1`…). → Renamed to `ceo/manager/advisor/staff1..7` **and** decoupled: derived from a registry, never re-hardcoded.
- **(C) LOGIC-COUPLING** — code that greps Japanese/theme strings to make a decision. → **Design bug. Eliminated** via structured signals + capability flags. (Full catalog in §8.)

> **Verified NEGATIVE findings** (so we don't over-engineer): busy-detection is theme-independent (it scrapes the CLI's own English/glyph TUI, not our theme); `稼働中/待機中/不在` are display labels off a numeric return code; dashboard headers are not parsed by any script; ntfy intent is matched by LLM judgment, not code. These are safe — only the §8 sites are true logic bugs.

---

## 6. Subsystem specifications (reverse-engineered — full detail in `docs/reference/`)

Each subsystem was reverse-engineered from the working code. Summaries below; **authoritative detail (schemas, file:line, control flow, mitigations) in the linked reference.**

### 6.1 Message Delivery & Watcher Engine → `docs/reference/01_delivery_engine.md`
Per-agent `inbox_watcher` daemon watches `queue/inbox/{agent}.yaml`; wakes the agent via a 3-tier priority ladder (self-watch → skip-if-busy → tmux send-keys) and a 3-phase time escalation (0–2min nudge / 2–4min escape+nudge / 4min+ `/clear`, 5-min cooldown). `inbox_write.sh` is the sole locked writer (mkdir+flock, atomic tmp+rename, overflow cap 50). Stop hook re-feeds unread mail and (today) greps prose for completion — **the marquee landmine C1**. Carries the most scar tissue: see the "preserve verbatim" list in the reference.

### 6.2 Startup, Topology & Environment → `docs/reference/02_startup_topology.md`
`shutsujin_departure.sh` builds two tmux sessions — orchestrator (`shogun`→`ceo`) isolated from a 3×3 worker grid (`multiagent`→`office`) — stamps each pane with `@agent_id` (the canonical self-id: `tmux display-message -t "$TMUX_PANE" -p '#{@agent_id}'`), launches each CLI, spawns watchers. `first_setup.sh` installs deps + edits shell rc. Weak points: bash 3.2 landmine, no shipped `cli:` template (silently runs claude-everywhere), `log_error` undefined, send-keys injection, in-place config mutation.

### 6.3 CLI Adapter & Multi-CLI Abstraction → `docs/reference/03_cli_adapter.md`
The reusable core: one orchestrator drives 7 CLIs (claude/codex/copilot/kimi/opencode/cursor/antigravity). Contract = "given agent_id → launch / reset-context / model-switch / instruction-file." Today it's `case`-ladders scattered across 3 files with a half-finished cursor→antigravity migration (cursor silently unreachable), the bash-3.2 `${,,}` bug, and python-per-read coupling. **Redesign target: one declarative per-CLI descriptor.**

### 6.4 Data Model, State, Status & Git Policy → `docs/reference/04_data_model.md`
`queue/` YAML files are the source of truth (tasks nested under `task:`, reports top-level). Lifecycle `idle→assigned→done|failed` with `blocked_by` deps and a redo-via-`/clear` protocol. **Critical bug: status-vocabulary drift** (docs vs slimmer enums disagree → `blocked`/`failed` tasks never archive). Task/report YAMLs are written with **no lock** (RACE-001). Status detection is rc-based and theme-neutral (good — preserve).

### 6.5 Persona, Instructions & Theme Coupling → `docs/reference/05_persona_theme.md`
Instruction generation has **3 layers**; Claude agents load hand-edited `instructions/{role}.md` while non-Claude load `generated/{cli}-{role}.md` built from a thinner source — **they diverge by 724–1252 lines, so a Claude-manager and a Codex-manager obey different rules** (invisible drift; CI doesn't catch it). Full rename blast-radius with counts, the landmine catalog, and proposed bilingual personas are here.

---

## 7. Naming glossary & rename map (the B layer)

Canonical ids are English and **opaque** — code never parses them for meaning (meaning comes from the registry, §10.1).

| Concept | Reference id | New id | tmux | Notable coupling to undo |
|---|---|---|---|---|
| Human boss | lord | `thep` | (none) | pure display — cheapest (17 occ, 0 identifiers) |
| Orchestrator | shogun | `ceo` | session `ceo` (was `shogun`) | **overloaded 4 ways:** persona + session name + `shogun_to_karo.yaml` path + human pane → all derive from registry now |
| Manager | karo | `manager` | `office:0.0` | report-sink literal in stop hook → config value |
| Advisor | gunshi | `advisor` | `office:0.8` | model default + report path |
| Worker ×7 | ashigaru1..7 | `staff1..7` | `office:0.1`..`0.7` | **largest blast radius (1638 occ)**; numeric suffix semantic → preserve 1-7 + glob patterns |
| Command queue | `shogun_to_karo.yaml` | `ceo_to_manager.yaml` | — | path prefix rename |
| Worker grid session | `multiagent` | `office` | — | session rename |

Renaming is driven by the registry + a scripted path/tmux rename; the **only true logic edits are the ~10 landmine sites in §8.**

---

## 8. LOGIC-COUPLING landmine catalog (MUST-FIX — the C layer)

These are the sites where the rewrite must replace string-matching with structured signals. Eliminating them is what makes the Thai persona safe.

| # | Reference site | What it greps | Decision | Fix in rewrite |
|---|---|---|---|---|
| **C1** | `stop_hook_inbox.sh:100` | `任務完了\|完了でござる\|task completed…` | auto-notify manager of **completion** | **structured sentinel** — agent writes `status: done` to report YAML (or emits `<<DONE>>`); hook reads the field. Code never greps prose. |
| **C2** | `stop_hook_inbox.sh:104` | `エラー.*中断\|abort\|failed.*stop` | auto-notify manager of **error** | same — `<<ERROR:{task_id}>>` sentinel → report `status: failed` |
| C3 | `session_start_hook.sh:37-91` | `case AGENT_ID in shogun\|karo\|gunshi)…ashigaru*)` | role-from-id + injects per-role Japanese recovery text | role from registry; recovery text from `personas/` data |
| C4 | `inbox_watcher.sh` ×9 (527,730,898,985,1072,1111,1162,1250,1283) | `"$AGENT_ID" = "shogun"` | suppress keystroke/escalation on human pane | boolean `is_human_facing` flag |
| C5 | `stop_hook_inbox.sh:42-45,75,134` | `"$AGENT_ID" = "shogun"` | skip hook / watch dashboard | `is_human_facing` / `watches_dashboard` flags |
| C6 | `cli_adapter.sh:353-362,486-492` ; `ratelimit_check.sh:56` ; `agent_status.sh:169` ; `build_instructions.sh:333,369` | literal `shogun/karo/gunshi` + `startswith('ashigaru')` | role→instruction-file, role→default-model, agent lists | central registry lookup (`role_for`, `model_for`, `is_worker`) |
| C7 | stop-hook unread count `grep -c 'read: false'` | exact YAML serialization | count unread | parse YAML, never grep |
| C8 | tests: `mock_cli.sh:112`, `test_stop_hook.bats:58,76,128,144` | `任務完了` | assert hook behavior | rewrite tests against the new sentinel (move in lockstep with C1) |

---

## 9. Aggregated weak points to fix (prioritized)

**P0 — correctness/silent-failure (fix in v1):**
1. **Prose-coupled completion detection (C1/C2)** — Thai persona silently breaks the workflow. *Highest risk.*
2. **Status-vocabulary drift / no enum / no schema validation** — `blocked`/`failed` tasks never archive; nothing validates a written YAML.
3. **bash 3.2 portability** — `${,,}` / `declare -A` fail on stock macOS; `get_cli_type` degrades every agent to claude with `Invalid CLI type ''`.
4. **RACE-001** — task/report YAMLs written with no lock; concurrent writers corrupt silently.
5. **Instruction-layer drift** — Claude vs non-Claude agents obey different rules (724–1252 line divergence), CI-invisible.

**P1 — robustness/maintainability:**
6. cursor allow-list regression (silent downgrade to claude); reset/model-switch knowledge duplicated across 3 layers.
7. python-per-read config coupling (slow; silent claude-fallback if `.venv` broken); two YAML parsers (grep|awk vs PyYAML).
8. No shipped `cli:` template → multi-CLI capability dormant/undiscoverable.
9. `log_error` undefined; send-keys command injection; launch-time mutation of `settings.yaml`.
10. macOS self-watch never detected (fswatch vs inotifywait) → every macOS agent falls to send-keys.

**P2 — hygiene/later:**
11. Branch policy dormant + silently off (ship default + health check); ratelimit advisory-only (add an action: pause/failover); timestamp inconsistency (one tz-aware helper); de-dup the 627-line generator monolith; vestigial bare `generated/{role}.md`.

---

## 10. Target architecture

### 10.1 Theme/role registry — `config/theme.yaml` (the keystone, fixes C3–C6 + B layer)
```yaml
locale: th            # en | th — selects display strings system-wide
sessions:
  orchestrator: ceo   # tmux session for the CEO pane
  workers: office     # tmux session for the worker grid
roles:
  thep:    {display_th: เทพ,       display_en: Boss,    human: true}              # no agent_id, no pane
  ceo:     {display_th: ซีอีโอ,     display_en: CEO,     model: opus,   pane: "ceo:main",   is_human_facing: true, is_orchestrator: true, writes_command_queue: true, watches_dashboard: true}
  manager: {display_th: ผู้จัดการ,  display_en: Manager, model: sonnet, pane: "office:0.0",  is_command_layer: true, owns_dashboard: true, report_sink: true}
  advisor: {display_th: ที่ปรึกษา,  display_en: Advisor, model: opus,   pane: "office:0.8",  is_command_layer: true, is_reviewer: true}
  staff:   {display_th: พนักงาน,    display_en: Staff,   model: sonnet, pane: "office:0.{n}", count: 7, is_worker: true, reports_to: advisor}
```
Capability flags replace every name-match: `is_human_facing` (suppress keystroke injection, never `/clear`/Escape), `is_command_layer` (no auto context-reset, no Phase-3 `/clear`), `is_worker` (full task lifecycle), `report_sink` (where completion notices go), etc. **A theme swap is a one-file edit; logic files are never touched.**

### 10.2 Agent registry (fixes "who exists", positional vs id dual-truth)
`config/agents.yaml` (or a `cli:` block) lists each agent: `{id, role, index, cli, model, effort, thinking, env}`. Role/rank/worker-index are **explicit fields**, never parsed from the id. Startup stamps `@agent_id` + `@agent_role` + `@agent_index` per pane and asserts the positional map equals the `@agent_id` map (fail loud on mismatch).

### 10.3 CLI adapter = one declarative descriptor per CLI (fixes 6, dup-knowledge)
One record per CLI carrying: `launch_template`, `reset_cmd`, `model_switch: full|same-cli|restart|none`, `exit_sequence`, `send_keys_profile` (tolerates C-c? needs suggest-UI dismissal? gap timings), `ready_pattern`, `ratelimit_probe`, `instruction_path_template`. Every consumer reads the descriptor. **Adding CLI #8 = one record, zero code edits.** Preserve: per-CLI reset semantics (claude `/clear`, codex/opencode `/new`, cursor `/new-chat`, copilot C-c+relaunch), Codex never-C-c-when-idle + suggest-UI dismissal, OpenCode `--agent` + pinned TUI config, `gemini/agy→antigravity` aliasing, Claude OAuth-usage API (the one structured signal).

### 10.4 State & data layer (fixes 2, 4)
- **One canonical status enum** for tasks and cmds: `idle | blocked | assigned | in_progress | done | failed | cancelled`. Defined once, validated on every write.
- **Schema validation at the write boundary** (JSON-Schema or pydantic per type). Pick ONE shape (drop the nested-`task:` vs top-level split).
- **Universal locking** — generalize the mailbox lock pattern (mkdir+flock, atomic tmp+rename) to ALL queue writes. *v1 keeps YAML* (stay close to old behavior); SQLite is a documented future option if FK/transaction needs grow.
- Uniform tz-aware ISO-8601 timestamps (one helper). FK awareness for `parent_cmd`/`blocked_by`/`redo_of`.

### 10.5 Structured completion signal — CLI-AGNOSTIC (fixes C1/C2; works for claude AND codex)
Agents **never** signal completion in prose. The signal is a **structured field in the report YAML**: the agent writes `status: done|failed` (via `queue_write`, which validates + locks it). A single authority — `notify_completion.py` — reads that field and notifies the report-sink on the done/failed edge, **deduped** by `(agent, task_id, status)`.

Why a file, not a hook (the codex lesson): Claude Code has a `Stop` hook; **Codex does not**. The reference made non-claude agents notify by hand (fragile — depends on the agent remembering). Reading the report YAML works uniformly for **every** CLI and depends on no hook. Triggers:
- **Backstop (CLI-agnostic):** the inbox watcher calls `notify_completion.py` each cycle → covers codex and any future CLI.
- **Accelerator (claude):** the `Stop` hook (wired in `.claude/settings.json`) calls the same authority for immediacy, so claude doesn't wait for the next watcher tick.

The canonical status value is `failed`, never `error` (the `<<ERROR>>` sentinel, if used, is human-readable flavor only — not the trigger). Theme- and language-independent → the Thai (or any) persona is safe; code never greps display language. This is strictly more robust than the reference's two divergent paths (claude-hook vs manual-codex).

### 10.6 Instruction generation (fixes 5, de-dup)
Collapse to **one source per role** (`roles/{role}_role.md` + `common/*`). Persona text moves to **data** (`personas/{role}.{en,th}.md`). Build composes `rules (theme-free) + persona (theme data, locale-selected) + cli_tools`. CI asserts the Claude path and generated path share one body. The 4 near-duplicate `generate_*` sed pipelines collapse to one parameterized function.

### 10.7 Portability shim
Re-exec under a discovered bash ≥4 OR eliminate bash-4 syntax (`tr '[:upper:]' '[:lower:]'`, `case` lookups instead of `declare -A`); startup bash-version assert; single YAML reader (drop grep|awk; load config once, not python-per-read); define all log helpers; `printf %q` every interpolated path; a small platform-abstraction for file-watcher / timeout / in-place-sed / inbox-location (macOS fswatch + Linux inotify behind one interface, fixing macOS self-watch).

### 10.8 Scar tissue to PRESERVE (as a parity contract, not a wish list)
In a rewrite "verbatim" is impossible — we re-implement, so each hard-won mitigation can silently regress. This list is therefore a **contract**: every row ships with a regression test (§13) that *reproduces the original failure* and asserts the new system survives it. If a row has no passing parity test, that mitigation is **not** considered preserved.

| ID | Mitigation | Original failure it prevents |
|---|---|---|
| M1 | idle-flag never removed on nudge | false-busy → permanent nudge-skip deadlock |
| M2 | inotify rc=1 = inode-replaced → treat as event | atomic rename hides new mail; agent never woken |
| M3 | Codex never `C-c` when idle + suggest-UI dismissal | `C-c` exits Codex; lost keystroke |
| M4 | redo via new versioned `task_id` + `/clear` (never `task_assigned`) | agent thinks it's already done; stale-context race |
| M5 | stop-hook loop-break (exit 0) | infinite block / 55s "Stop hook error" hang |
| M6 | auto-recovery dedup + cancelled/idle guard | duplicate re-assign; cancellation-vs-`/clear` race |
| M7 | CLI fail-closed to codex-safe on unknown | wrong reset verb destroys a session |
| M8 | busy-guard + 5-min `/clear` cooldown | nudge-during-clear race; clear storms |
| M9 | atomic write + universal lock; single-writer ownership | RACE-001 corruption on concurrent write |
| M10 | 3-phase escalation + priority wake ladder | stuck-idle agent never recovers / nudge spam |
| M11 | 30s loop timeout + inbox→Linux-FS symlink (WSL2) | `/mnt/c` inotify gap → missed events |

---

### 10.9 Acceptance & parity strategy (the rewrite's insurance)
The whole "old code as reference-spec" premise only pays off if equivalence is *verified*, not assumed. Acceptance = three gates, all green on **macOS and Linux**:
1. **Mitigation parity (§13):** every M-row above has a regression test reproducing the original failure mode.
2. **Behavioral parity:** golden tests for the observable contracts — inbox message schema, nudge format (`inbox{N}`), per-CLI launch/reset strings, task lifecycle transitions, escalation timings.
3. **End-to-end round-trip:** CEO assigns → staff acts → emits `<<DONE>>` → manager notified → dashboard updates, with zero prose-greps anywhere in the path.
"Probably equivalent" is not acceptance. A mitigation with no passing parity test is a regression risk, reported as such.

---

## 11. Phased build plan (walking-skeleton first)

**Principle: prove the architecture end-to-end on the smallest possible slice before widening.** A rewrite's biggest risk is an architectural flaw discovered late; a bottom-up layer cake (data→adapter→delivery→startup) hides the riskiest integration (tmux pane + watcher + self-id + sentinel round-trip) until the end. So Phase 1 is a *vertical* slice that runs, and every later phase widens it. Each phase has a clear **Definition of Done** and ships its own tests.

- **Phase 0 — Scaffold & contracts.** Repo skeleton, `config/theme.yaml` + `config/agents.yaml`, status enum + YAML schemas, bash-version guard + portability shim, test harness (bats + pytest), minimal CI. *DoD: `make check` green on an empty system.*
- **Phase 1 — Walking skeleton (THE proof).** Thinnest vertical slice that runs end-to-end: **`ceo` + `staff1`, claude-only**, minimal registry + locked inbox + one watcher + the **structured-sentinel stop hook** + a minimal launcher. *DoD: CEO assigns a task → staff1 acts → emits `<<DONE>>` → hook notifies → round-trip closes, with **zero prose-greps** in the path. This validates the whole architecture (self-id, theme registry, capability flags, delivery, structured signal) in week 1.*
- **Phase 2 — Widen roles + state rigor.** Add `manager` + `advisor` + `staff2..7`; canonical status enum + schema validation + universal locking; full task lifecycle + redo-via-`/clear`; report-sink routing (staff→advisor→manager); dashboard owner; **migrate old memory** (`memory/MEMORY.md` + Memory-MCP entities → English, Q9). *DoD: 10-agent formation; lifecycle + redo + concurrent-write parity tests pass; seeded memory loads.*
- **Phase 3 — Delivery hardening (parity gate).** Full 3-phase escalation + priority wake ladder; supervisor; session-start hook (registry+persona-data driven). **All M1–M11 mitigation parity tests (§10.8/§13) land here.** *DoD: every M-row has a passing regression test against a mock CLI.*
- **Phase 4 — CLI adapter (claude + codex).** Declarative per-CLI descriptor with **claude + codex implemented** (the other 5 are post-v1 data); bash-safe `get_cli_type` (no `${,,}`/`declare -A`), registry-driven role/model, fail-closed-to-codex-safe on unknown. *DoD: launch/reset golden tests for claude + codex; runs under bash 3.2; unknown CLI degrades safely.*
- **Phase 5 — Startup & topology completeness.** Full launcher (two-session, 3×3 grid, pane stamping + positional==`@agent_id` assertion, watcher spawn), installer (English, macOS + Linux, idempotent, dep auto-install, no unchecksummed `curl|bash`). *DoD: clean machine → running formation on both OSes.*
- **Phase 6 — Instruction generation + content translation.** Single-source pipeline, persona-as-data bilingual EN/TH, locale switch, de-duped generator, CI sync check. **⚠ This phase contains the largest single content effort: translating the rule bodies to English** — `instructions/karo.md` alone is 946 lines of Japanese, plus protocol/task_flow/forbidden_actions/role files (see Q8 for the approach decision). *DoD: regenerate byte-stable; EN+TH both build; Claude path == generated body.*
- **Phase 7 — Peripherals.** Dashboard + viewer; ratelimit **with a real action** (pause/failover, not just warn); branch policy (shipped default + health check); ntfy; optional Bloom routing (Q6). *DoD: dashboard renders; ratelimit triggers an action in test.*
- **Phase 8 — Hardening & acceptance.** Full E2E suite, mock CLI, dry-run on macOS + Linux, docs (README EN/TH, ARCHITECTURE, runbook). *DoD: the three acceptance gates of §10.9 all green; zero SKIP.*

---

## 12. Open questions for owner

- **Q2.** Repo location — default `~/Desktop/jaosua-agents` (already created), fresh `git init`. Confirm.
- **Q4.** Tech-stack depth: v1 keeps **bash+python+tmux core + YAML state** (recommended — "ทำงานคล้ายเดิม", lowest risk). Shifting state to SQLite or moving more logic into Python is deferred unless you want it now.
- **Q5.** ✅ RESOLVED — **v1 = `claude` + `codex` only** (owner's machine has only these). The CLI adapter is still designed as a general descriptor table (§10.3), but only the claude + codex descriptors are implemented/tested in v1; the other 5 are post-v1 data additions.
- **Q6.** Keep the Bloom dynamic-model-routing engine (cli_adapter 644–1289) in v1, or defer? (It's complex and currently `off` by default.)
- **Q7.** Android app + `skills/` — confirm deferred to post-v1.
- **Q8.** ✅ RESOLVED — **rewrite the rule bodies fresh in English** from the reference behavior (not machine-translate). Cleaner and aligns with the subsystems being redesigned anyway. The reference Japanese (`instructions/*.md`) is read as spec, never copied.
- **Q9.** ✅ RESOLVED — **migrate the old memory if it exists.** Seed the new repo from the reference `memory/MEMORY.md` + Memory-MCP entities (lessons, incident log, preferences), translated to English. Tracked as a migration step in Phase 2.

---

## 13. Parity test checklist (the §10.9 contract, concretized)

Each mitigation from §10.8 ships with a named regression test that **reproduces the original failure**, then asserts the new system survives it. No green test ⇒ not preserved.

> **Status:** ✅ all of M1–M11 implemented and green in `tests/test_parity.sh` (`make parity`). The watcher's tmux layer is mockable, so these run deterministically with no real tmux / no LLM cost. The full real-CLI E2E (Phase 8) remains to be run on the host.

| ID | Test (name) | Reproduction → assertion |
|---|---|---|
| M1 | `test_idle_flag_persists_through_nudge` | nudge a busy agent → assert idle-flag still present → no deadlock on next idle |
| M2 | `test_atomic_rename_seen_as_event` | write inbox via tmp+rename (new inode) → assert watcher processes the new message |
| M3 | `test_codex_no_ctrlc_when_idle` | idle Codex pane → reset path → assert no `C-c` sent, suggest-UI dismissed |
| M4 | `test_redo_uses_versioned_id_and_clear` | redo a done task → assert new `task_id` + `redo_of` + `/clear`, never `task_assigned` |
| M5 | `test_stop_hook_loop_break_exit0` | re-entrant stop-hook → assert exit 0, no infinite block, no 55s hang |
| M6 | `test_autorecovery_dedup_and_cancel_guard` | trigger recovery twice + cancel race → assert single re-assign, cancelled task not revived |
| M7 | `test_unknown_cli_fails_closed_codex_safe` | unknown CLI type → assert codex-safe reset (`/new`, no `C-c`) |
| M8 | `test_clear_cooldown_and_busy_guard` | rapid escalations → assert ≤1 `/clear` per 5min, none during busy |
| M9 | `test_concurrent_queue_write_no_corruption` | 2 writers to one queue file → assert lock serializes, file valid (RACE-001) |
| M10 | `test_escalation_three_phases` | stuck-idle agent → assert nudge@<2m, escape@2–4m, /clear@4m+ |
| M11 | `test_loop_timeout_and_wsl_symlink` | simulate `/mnt/c` inotify gap → assert 30s timeout still processes mail |

Plus the §10.9 behavioral-parity goldens (inbox schema, `inbox{N}` nudge format, per-CLI launch/reset strings, lifecycle transitions) and the end-to-end round-trip.

---

*Reference specs (reverse-engineered, authoritative): `docs/reference/01_delivery_engine.md` · `02_startup_topology.md` · `03_cli_adapter.md` · `04_data_model.md` · `05_persona_theme.md`.*
