## Message Delivery & Watcher Engine

### Files

| File | Lines | Role |
|---|---|---|
| `scripts/inbox_watcher.sh` | 1370 | Per-agent daemon. Watches one agent's inbox YAML, decides whether/how to wake the agent (self-watch vs tmux send-keys), runs the 3-phase escalation ladder, executes special CLI commands (`/clear`, `/model`, context reset). |
| `scripts/inbox_write.sh` | 148 | Append-one-message writer. flock + atomic write into `queue/inbox/{agent}.yaml`. Sole supported mailbox-write path. |
| `scripts/stop_hook_inbox.sh` | 194 | Claude Code **Stop hook**. Fires at turn-end; greps `last_assistant_message` for completion/error, notifies `karo`, then BLOCKs the stop if the agent has unread inbox messages (re-feeds them). |
| `scripts/watcher_supervisor.sh` | 92 | Forever-loop supervisor. Every 5s starts a missing `inbox_watcher.sh` per registered agent (per-agent `flock`, exact-pane pgrep dedup). |
| `scripts/session_start_hook.sh` | 93 | Claude Code **SessionStart hook** (startup/resume/clear/compact). Emits role-specific "Session Start" recovery text to stdout (injected as `additionalContext`). |
| **`lib/agent_status.sh`** (174) | *delegated, load-bearing* | `agent_is_busy_check()` — busy/idle detection by scraping tmux pane text. The watcher's `agent_is_busy()` (watcher:832-852) and every nudge/escalation/`/clear` gate route through it. Cannot be omitted from the rewrite. |
| `lib/cli_adapter.sh` (1468), `scripts/switch_cli.sh` | *delegated deps* | `get_startup_prompt(agent_id)`; `switch_cli.sh` does full `/exit`→relaunch for `cli_restart`. Black-box dependencies. |

### Behavior & control flow

**A. Write path (`inbox_write.sh <target> <content> <type> <from>`)**
1. Validates 4 args non-empty (exit 1). Rejects self-send `from==target` (24-27).
2. Dangling-symlink recovery for `queue/inbox` (31-34). Inits inbox `messages: []` if absent.
3. `MSG_ID = msg_<YYYYMMDD_HHMMSS>_<8hex>` via `od` (macOS-portable, not xxd). Local ISO timestamp, no TZ.
4. Lock: `mkdir ${INBOX}.lock.d` spin (0.1s×50=5s) **then** `flock -w 5` fd200 if present. Two-layer (coexists with OpenCode mkdir locks).
5. Python (`.venv/bin/python3`) append + **overflow-trim to 50** (all unread + newest 30 read), tmp+`os.replace` atomic. 3 attempts, 1s backoff.

**B. Watcher startup (`inbox_watcher.sh <agent_id> <pane_target> [cli_type]`)**
1. `set -euo pipefail`. cli_type default claude; gemini/agy→antigravity.
2. OS detect: Darwin→need fswatch; Linux→need inotifywait. Sets WATCH_BACKEND.
3. claude → pre-create idle flag `${IDLE_FLAG_DIR:-/tmp}/shogun_idle_${AGENT_ID}` (avoid false-busy deadlock at welcome screen).
4. Sources cli_adapter.sh + agent_status.sh; pure-bash `timeout()` shim if none.
5. `process_unread_once` then main loop.

**C. Main loop (1307-1359)** event-driven, INOTIFY_TIMEOUT=30s. Linux inotifywait modify/close_write; macOS gtimeout fswatch (124→rc2). sleep 0.3 then dispatch: rc2=timeout, rc0/rc1=event. **rc=1 deliberately = event** (atomic rename replaces inode → DELETE_SELF; re-watch).

**D. `process_unread(trigger)` (1050-1290)** decision core:
1. Fast-path `get_unread_count_fast` (no lock); idle no-op short-circuit.
2. `get_unread_info` (locked)→`{count,has_task_assigned,specials[]}`. Specials marked `read:true` atomically at read time (471-485). Metrics written.
3. Specials first: clear_command→/clear (busy-gated unless shogun), model_switch (validate `^/model\s+\S`), cli_restart→switch_cli.sh.
4. If /clear sent: wait 5s (Karo-cancel race), enqueue deduped `[auto-recovery]` task_assigned unless task status cancelled/idle.
5. Normal wake-up: busy gate (claude→skip nudge, Stop hook delivers; codex→pause timer); context reset on task_assigned (per-CLI, suppressed for shogun/karo/gunshi); **escalation by age**: <120 Phase1 nudge, 120-240 Phase2 escape+nudge, ≥240 Phase3 /clear (5min cooldown; codex skip /clear; command-layer suppress /clear).
6. count==0: reset timers, touch idle flag, C-u clear input.

**E. `send_wakeup` ladder (880-973)**: FINAL_ESCALATION_ONLY suppress → 優先度1 self-watch skip → 優先度2 busy&&!shogun skip → throttle (60s/codex 300s) → 優先度3 send-keys (≤3 tries, C-u→text→Enter→verify via capture-pane grep). **Never returns 1** (set -e).

### Interfaces & data contracts

**Inbox YAML** (`queue/inbox/{agent}.yaml`):
```yaml
messages:
  - id: msg_20260629_120000_a1b2c3d4
    from: karo
    timestamp: "2026-06-29T12:00:00"   # local ISO no TZ
    type: task_assigned
    content: "..."
    read: false
```
Container key always `messages: []`. Overflow cap 50.

**Message types**: task_assigned (→context reset before nudge), cmd_new/report_received/report_completed/error_report (normal nudge), clear_command (→/clear busy-gated), model_switch (`^/model\s+\S`), cli_restart (→switch_cli.sh).

**Nudge format**: literal `inbox${N}` (N=normal unread). Text and Enter as SEPARATE send-keys. Gaps: 0.3s nudge; 1.0s before Enter for /clear; pre-clear C-c+0.5s for non-codex CLI cmds.

**Stop-hook I/O**: stdin `{stop_hook_active,last_assistant_message}`; stdout `{"decision":"block","reason":"..."}` or empty+exit0.

**Env vars**: IDLE_FLAG_DIR(/tmp), INOTIFY_TIMEOUT=30, ESCALATE_PHASE1=120, ESCALATE_PHASE2=240, ESCALATE_COOLDOWN=300, NUDGE_COOLDOWN_SEC=60/_CODEX=300, ASW_PHASE=2, ASW_NO_IDLE_FULL_READ=1, etc. Pane options: `@agent_id`, `@agent_cli`.

### Theme coupling

**(A) DISPLAY (translatable):** session_start_hook.sh:40-90 (戦国口調 recovery text); watcher:388-390 auto-recovery msg; stop_hook:102,106 notify content (タスク完了/エラー); stop_hook:190-194 block reason (inbox未読N件); all log strings.

**(B) IDENTIFIER (rename blast radius), occurrence KINDS:**
- (i) Runtime role conditionals: `[ "$AGENT_ID" = "shogun" ]` watcher 527,898,985,1072,1111,1162,1283; stop_hook:43. Triple `shogun||karo||gunshi` watcher 730,1250; session_start_hook:37,38,62 `case shogun|karo|gunshi) … ashigaru*)`.
- (ii) Hardcoded target: `inbox_write.sh karo` stop_hook:112 (report sink literal).
- (iii) Theme-prefixed path literals: `shogun_idle_${AGENT_ID}` used for EVERY agent (watcher 58,225,847,1069,1171,1278; stop_hook:59,128); supervisor lock `/tmp/shogun_watcher_start_${agent}.lock`.
- (iv) agent_id as path component: queue/inbox|tasks|reports|metrics, logs/.
- (v) tmux keys/dashboard: @agent_id, @agent_cli; dashboard.md watched only when shogun (stop_hook:76,135).
- (vi) CLI-type literals: claude|codex|copilot|kimi|opencode|antigravity|cursor.

**(C) LOGIC-COUPLING (design bugs):**
- **C1 (headline bug):** stop_hook:100 `grep -qiE '任務完了|完了でござる|報告YAML.*更新|report.*updated|task completed|タスク完了'`→report_completed; :104 `grep -qiE 'エラー.*中断|失敗.*中断|...|abort|error.*abort|failed.*stop'`→error_report. Completion inferred by regexing free-text last message. Thai persona ("เสร็จแล้วครับ") → regex misses → karo never notified.
- **C2 (theme-independent, NOT fixed by rename):** agent_status.sh:124 grep `(Working|Thinking|Planning|Sending|...|思考中|...処理中|実行中)`→busy; :74,82,86,104,110,114 match third-party TUI strings. Brittle vs CLI UI updates.
- **C3:** stop_hook:63,83,126,146 `grep -c 'read: false'` counts unread by matching exact yaml.dump serialization.

### Weak points / portability
1. **macOS self-watch never detected**: agent_has_self_watch pgrep `inotifywait.*` — macOS uses fswatch → 優先度1 always fails → every macOS agent falls to send-keys.
2. Three serialization contracts for one inbox file (inbox_write yaml.dump, watcher safe_dump, auto-recovery) + raw grep reader (C3 not parser-backed).
3. Python hard dep mid-loop (.venv/bin/python3 multiple times/cycle); broken venv → silent count 0 → never woken.
4. Theme literal `shogun_` baked into infra paths (idle flag, supervisor lock) — decouples filename from actual agent; rename trap.
5. Busy detection = screen-scraping (C2); structured idle-flag only for claude.
6. Hand-rolled portability shims (timeout(), od, gtimeout-124, fswatch poll).
7. `set -euo pipefail` fragility — send paths must always return 0 or daemon dies.
8. Sleep-calibrated timings (magic numbers, no handshake).
9. stop_hook 55s inotifywait block holds turn open.

**Hard-won races/mitigations to PRESERVE:** two-layer lock (mkdir.d + flock fd200); atomic tmp+os.replace; **inotify rc=1=inode-replaced→event**; 30s loop timeout (WSL2 /mnt/c safety); /clear 30s busy-cooldown; **idle flag never removed on nudge** (else false-busy deadlock); stop_hook_active loop break (exit0 avoids 55s hang); stale-busy>5min→force idle flag; auto-recovery dedup + cancelled/idle guard; self-send reject; CLI fail-closed-to-codex-safe on unknown; send_wakeup never return 1; dangling-symlink recovery; supervisor flock -n 9 + exact-pane pgrep; specials marked read:true inside locked read (crash-safe, no double /clear).

### Rewrite recommendations
**Preserve verbatim:** 3-phase escalation ladder + 5-min /clear cooldown; 優先度1→2→3 wake ladder; per-CLI command map (claude /clear, codex/opencode /new, cursor /new-chat, copilot Ctrl-C+restart); atomic-write + two-layer lock; inotify rc=1-as-event; idle-flag-never-removed; stop_hook loop-break; auto-recovery dedup+cancelled-guard; CLI fail-closed-to-codex-safe.

**Redesign:**
1. Replace identity-string role logic (B-i/ii/iii) with **capability flags** in the registry: `human_attended` (suppress keystrokes, never /clear/Escape), `command_layer` (no auto context-reset, no Phase-3 /clear), `worker` (full lifecycle). So thep/ceo/manager/advisor/staff aren't re-hardcoded literals. Parameterize `shogun_idle_`/`shogun_watcher_start_` → theme-neutral `agent_idle_`.
2. Make report-sink (karo/manager) a config value: `inbox_write.sh "$REPORT_SINK"`.

**Remove LOGIC-COUPLING:**
- **C1:** kill the NL completion/error regex. Agent emits a **structured completion signal** — `status: completed|error` in report YAML or typed inbox message — hook reacts to the field. Theme/language independent.
- **C2:** keep but isolate per-CLI busy strings in adapter table; prefer structured idle-flag for EVERY CLI (each CLI's turn-end hook writes flag); pane-scrape = quarantined fallback. Rename does NOT fix C2 — don't bundle.
- **C3:** count unread by parsing YAML, never grep.

**Incidental:** consider one long-lived watcher process per host (one loop, N inboxes) to cut per-event venv cost — only after structured-signal redesign.
