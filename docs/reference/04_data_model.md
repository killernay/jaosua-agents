## Data Model, State, Status & Git Policy

### Files
| Path | Lines | Role |
|------|------|------|
| `queue/tasks/{agent}.yaml` | — | Per-agent task slot (1 file = 1 agent's current task). SoT. |
| `queue/reports/{agent}_report.yaml` | — | Per-agent completion report. SoT. |
| `queue/inbox/{agent}.yaml` (+.lock,.lock.d) | — | Per-agent mailbox. Locked writes. |
| `queue/metrics/{agent}_selfwatch.yaml` | — | Inbox-watcher telemetry. |
| `queue/shogun_to_karo.yaml` | — | Command queue (cmd_xxx). Not in tree; schema in shogun.md:118-133. Parent of all tasks. |
| `queue/ntfy_inbox.yaml`, `saytask/streaks.yaml`, `queue/archive/**` | — | Push-inbox, streak counter, slimmer archive sink. |
| `lib/agent_status.sh` | 174 | Status-detection lib (agent_is_busy_check, get_pane_state_label). |
| `scripts/agent_status.sh` | 258 | CLI status table; sources lib; reads task+inbox YAML. |
| `scripts/dashboard-viewer.py` | 323 | Stdlib HTTP server rendering dashboard.md (no structured parse). |
| `scripts/slim_yaml.py` (504) + `slim_yaml.sh` (58) | — | Archives terminal/read items; de-facto status-enum enforcer. |
| `lib/branch_policy.sh` (135), `branch_drift_check.sh` (77), `auto_merge_short_lived.sh` (150) | — | Git branch policy. Reads settings.yaml:branch_policy (absent→dormant). |

dashboard.md does NOT exist in tree (runtime artifact by karo/gunshi). settings.yaml (26 lines) = only language/shell/skill/logging; no branch_policy, no formation.

### Data contracts
Live queue files are **idle stubs**. Full schemas reconstructed from writers + instructions.

**A. Task YAML** `queue/tasks/{agent}.yaml` — **nested under `task:` wrapper** (karo.md:317-342):
```yaml
task:
  task_id:     subtask_001          # ashigaru: subtask_NNN[suffix]; gunshi: gunshi_strategy_NNN
  parent_cmd:  cmd_001              # FK → shogun_to_karo.yaml
  bloom_level: L3                   # L1-3=ashigaru, L4-6=gunshi
  type:        strategy             # gunshi only: strategy|analysis|design|evaluation|decomposition
  description: "..."                # *Quality rules live here as FREE TEXT — NOT a typed field*
  target_path: "hello1.md"          # optional repo-relative output
  context_files: [...]              # gunshi tasks
  echo_message: "🔥 足軽1号…"        # shout-mode persona (THEME/DISPLAY)
  blocked_by:  [subtask_001,...]    # presence forces status=blocked
  redo_of:     subtask_097d         # set only on redo
  status:      assigned
  timestamp:   "2026-01-25T12:00:00"
  # project: <id> → context/{project}.md
```
**No `assignee` field — assignment is by filename** (positional ownership = identifier-coupling).

**B. Report YAML** `queue/reports/{agent}_report.yaml` — **top-level (no wrapper)**.
*Ashigaru* (ashigaru.md:188-210): worker_id, task_id, parent_cmd, timestamp, status(done|failed|blocked), result{summary,files_modified,notes}, **skill_candidate{found,name,description,reason} (MANDATORY)**, optional purpose_gap.
*Gunshi* (gunshi.md:327+): adds result.type + result.analysis, QC reports carry pass/fail aggregations. Idle stub = {worker_id,task_id:null,timestamp:"",status:idle,result:null}.

**C. Inbox YAML** `queue/inbox/{agent}.yaml` — written ONLY by inbox_write.sh:80-119: `messages:[{id,from,timestamp,type,content,read}]`. types: cmd_new, task_assigned, report_received, clear_command(→/clear|/new), model_switch(→/model), ad-hoc. Overflow cap 50. Self-send rejected.

**D. Metrics** `queue/metrics/{agent}_selfwatch.yaml` — ONLY by inbox_watcher.sh:208-215 (full overwrite/tick): agent_id, timestamp(tz-aware), unread_latency_sec, read_count, bytes_read, estimated_tokens.

**E. Command queue** `queue/shogun_to_karo.yaml` (shogun.md:118-133): `commands:` (OR legacy `queue:`) [{id:cmd_001, timestamp, north_star, purpose, acceptance_criteria[], command, project, priority, status:pending}].

**F. Streaks** `saytask/streaks.yaml`: streak{current,last_date,longest}, today{frog,completed,total}.

### Task lifecycle state machine
Documented (karo.md:407-413): `idle → assigned → done|failed`; with deps `idle → blocked → assigned → done|failed`.
- Redo: done/failed → karo writes NEW task_id (subtask_097d→subtask_097d2) + redo_of + type:clear_command inbox → watcher sends /clear → agent re-reads fresh.
Writers: **karo** writes task YAML (decompose, status, blocked_by; flips blocked→assigned when blocked_by empties; cmd-completion + purpose validation → streaks). **ashigaru/gunshi** write ONLY own report YAML, never others' task YAML. **slimmer** resets terminal task → idle stub + archives.

**⚠ STATUS-VOCABULARY DRIFT (critical contract bug):**
| Source | active/non-terminal | terminal |
|--------|--------|--------|
| Docs (karo.md:407, ashigaru.md:195) | idle, blocked, assigned | done, failed |
| Task slimmer (slim_yaml.py:22,24) | TASK_ACTIVE={idle, assigned, pending_blocked} | TERMINAL={done, cancelled, paused} |
| cmd slimmer (slim_yaml.py:23-24) | ACTIVE={pending, in_progress, blocked} | TERMINAL={done, cancelled, paused} |
Consequences: documented `blocked`/`failed` task is neither active nor terminal → hits "non-canonical status" warning (slim_yaml.py:220-223) → **never archived/reset**. `pending_blocked`(code)≠`blocked`(docs); `failed` unhandled in task path; `cancelled/paused` code-only & undocumented. No shared enum, no validation. Strongest evidence of YAML-as-DB fragility.

### Agent status detection (theme-neutral!)
**RC-based: `agent_is_busy_check` returns 0=busy/1=idle/2=absent (lib/agent_status.sh:33-129); callers map rc→label. NOTHING greps our Japanese labels for decisions** (verified: grep 稼働中|待機中|不在 in lib/scripts outside echo/comment = empty). Order: OpenCode blank/animation/interrupt → Cursor ctrl+c/Plan → `esc to`(Claude) → `? for shortcuts`/`❯` idle → text markers `Working|Thinking|Planning|...|思考中|...処理中|実行中`.
| Strings | Where | Class |
|---------|-------|-------|
| 思考中,考え中,計画中,送信中,処理中,実行中 (+EN) | lib/agent_status.sh:124 | **CLI-EXTERNAL** — CLI tool's own spinner text. Japanese but NOT our theme. Do NOT rename; harden vs locale/tool change. |
| 稼働中/待機中/不在 | lib:170-173; scripts/agent_status.sh:59-63,117 | **THEME/DISPLAY (A)** — output labels only, never matched. Trivially swappable. |
| BUSY/IDLE/N/A | scripts/agent_status.sh:53-57 (--lang en) | DISPLAY (neutral). |

**CORRECTION to brief:** agent_status.sh:~6 is a header comment, NOT a logic grep. No logic-coupling on our theme in status detection (clean point to preserve). Status table also reads task YAML (get_task_info:176-195, tolerates nested/flat) + inbox unread (get_unread_count:198-216) via venv PyYAML; degrades to ---/? if absent.

### Dashboard model
Secondary artifact (karo's summary; YAML queue authoritative). Not git-tracked. Writers (only 2): **karo** (task status, streaks, 🚨要対応 action-required, karo.md:568-588); **gunshi** (QC-results aggregation only during QC flow, gunshi.md:147,171-191; F006 forbids ad-hoc edits). Shogun reads never writes; ashigaru never touch. Sections: 🚨要対応 (lord-decision: skill candidates, copyright, tech choices, blockers, questions; resolved→✅解決済み), per-agent deliverables, streak/Frog, QC results. Adding 🚨 heading triggers ntfy push. **Parser = none.** dashboard-viewer.py = stdlib HTTP server (port 8787), serves raw file at /api/dashboard, polls st_mtime at /api/mtime every 1.5s, renders client-side via marked.js. Does NOT read YAML/parse sections — zero data-model coupling.

### Git/branch policy
Config-driven via settings.yaml:branch_policy (lib/branch_policy.sh:33-80): allowed_long_lived([0]=primary), short_lived_pattern(regex), max_age_seconds, monitored_repos, ntfy_topic.
- Layer1 drift (branch_drift_check.sh): fetch+prune, branches not in allowed_long_lived older than max_age → [DRIFT] + ntfy. Read-only.
- Layer3 auto-merge (auto_merge_short_lived.sh): same + branch_name=~short_lived_pattern. Stale: checkout primary, pull --ff-only, merge --no-edit, push, **delete remote branch + local -d**; conflict → merge --abort + skip. Guardrails: skips non-git + **dirty worktrees**, restores original branch, --dry-run short-circuits.
- **Dormant**: no branch_policy block in live settings.yaml → every query SystemExits.
- Destructive-op guardrails (CLAUDE.md agent-layer): D003 no push --force, D004 no reset --hard/clean -f, D002 no rm -rf out-of-tree, Tier-2 stop at >10 deletes. Auto-merge's remote-branch delete = the one sanctioned destructive git action, gated by ff-pull + clean + age + pattern.

### Theme coupling
**(A) DISPLAY:** 稼働中/待機中/不在 (lib:170-173, scripts:59-63,117); echo_message persona; ntfy templates ✅完了/🔥ストリーク; 🚨要対応 heading; viewer lang=ja/ja-JP locale.
**(B) IDENTIFIER (rename blast radius):** CANONICAL_TASKS={ashigaru1..8,gunshi}, CANONICAL_REPORTS (slim_yaml.py:18-19, gates archive vs idle-stub at :83,220,270); `if agent_id=='karo':` gates cmd-queue slimming (:482); fallback formation AGENTS=(karo ashigaru1..gunshi) (scripts/agent_status.sh:169); filename ownership queue/{tasks,reports,inbox,metrics}/{agent}.yaml; inbox routing targets; report flow ashigaru→gunshi→karo; id prefixes subtask_/cmd_/gunshi_strategy_.
**(C) LOGIC-COUPLING:** **NONE on our agent-role theme** — status detection rc-based. karo.md:482 doc-pattern `grep -l "parent_cmd: cmd_XXX" queue/tasks/ashigaru*.yaml` couples glob to `ashigaru*` (identifier B-adjacent), not Japanese. External-dependency strings (do NOT rename): Japanese CLI spinner words lib:124.

### Weak points
1. **No status enum, no schema validation, vocab drift** (headline) — docs vs slim_yaml.py:22-24 vs cmd-status disagree; documented blocked/failed never archive (:220-223); task & cmd vocab conflated in one module.
2. **Two schema shapes** — tasks nested under task:, reports/cmds top-level; permanent legacy/current branching (uses_legacy_task_status :75-76, task=data.get('task',data); commands vs legacy queue key).
3. **Locking asymmetry → RACE-001** — inbox writes (mkdir+flock) and slimmer (flock) lock; **task & report YAMLs written with NO lock**; integrity rests on single-writer-by-convention. Concurrent writer (karo unblock while slimmer resets, or 2 karo subagents) → corruption, no detection.
4. **YAML-as-DB fragility** — every read shells venv PyYAML; missing .venv silently degrades; no transactions, no referential integrity (parent_cmd FK unenforced; orphan redo_of/dangling blocked_by invisible); full-file rewrite per mutation.
5. **Dashboard no parser/contract** — free-form markdown; 🚨要対応 detection = human/line-count heuristic; viewer can't surface stale/missing sections (only mtime diff).
6. **Branch policy dormant & silently failing** — unconfigured → every script SystemExit; no health signal guardrail is off.
7. **Timestamp inconsistency** — inbox/report naive local, selfwatch tz-aware; is_old_timestamp must paper over both.

### Rewrite recommendations
**Preserve:** rc-based theme-neutral status detection (0/1/2) + CLI-specific ordering (externalize CLI marker strings incl lib:124 locale words into per-CLI config table); single-writer-per-file ownership + locked-mailbox (atomic tmp+rename, overflow cap, self-send guard) — generalize lock to ALL queue writes; cmd→subtask→completion→streak lifecycle + redo-via-/clear race elimination; dashboard as derived secondary view + dumb mtime-poll viewer.
**Redesign:** (1) **One canonical status enum** for tasks+cmds (idle/blocked/assigned/in_progress/done/failed/cancelled), defined once, validated on every write; kill pending_blocked vs blocked drift; failed/cancelled first-class in archiver. (2) **Schema validation at boundary** (JSON-Schema/pydantic per type in write path); eliminate nested-task: vs top-level split — pick one shape. (3) **Theme-neutral identifiers** — derive CANONICAL_TASKS, fallback formation, agent_id=='karo' from single roster config (role→display-name map); filenames keyed by neutral ids (staff1, manager); display names (thep/ceo/manager/advisor/staff) resolved only at render → rename blast radius shrinks to one config file. (4) **Robust shared state** — move from many free-rewritten YAML to single-writer-safe store (SQLite or per-record append + real lock) → transactions + FK enforcement; kill no-lock task/report race; keep YAML only as export/inspection view. (5) **Uniform tz-aware ISO-8601** everywhere; one helper. (6) **Branch policy** — ship default branch_policy block + health check warning when unconfigured. (7) Treat CLI spinner strings (lib:124) as explicit versioned external contract with fallback, separate from theme layer.
