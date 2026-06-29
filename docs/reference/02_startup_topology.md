## Startup, Topology & Environment

### Files
| File | Lines | Role |
|------|-------|------|
| `shutsujin_departure.sh` | 1122 | Daily launcher/orchestration entrypoint. Kills old sessions, (re)builds queue+dashboard, creates both tmux sessions, sets per-pane @agent_id/@model_name/@agent_cli, launches each CLI, starts inbox_watcher per agent, ntfy listener + MCP health check. |
| `lib/cli_adapter.sh` | 1469 | CLI abstraction (sourced). agent_id → cli_type/model/effort/thinking/instruction-file/command + Bloom routing. **Where theme strings drive control flow.** |
| `first_setup.sh` | 1066 | One-time installer. Deps (tmux, Node/nvm, python3, venv+PyYAML, flock, fswatch/inotify), shell-rc edits (PATH, css/csm/dash), dir scaffold, config seed, Memory MCP, WSL tuning. Comments englishized; zsh-rc added. |
| `setup.sh` | 12 | Shim → `exec shutsujin_departure.sh "$@"`. |
| `config/settings.yaml` | 26 shipped | Only language, shell, skill, logging. **No `cli:` section.** |
| `config/projects.yaml` | 9 | Project registry; not read at launch. |
| `scripts/mcp_health_check.sh` | 49 | Post-launch: for each pane @agent_cli==codex greps capture for MCP-init failure. |
| `scripts/setup_cron.sh` | 46 | Standalone crontab installer for branch-policy. No theme coupling. |

Shared dep: every cli_adapter config read shells to `.venv/bin/python3` + PyYAML. shutsujin (:38-55) preflights/auto-creates .venv → missing venv self-heals on first launch.

### Behavior (shutsujin, numbered)
1. Bootstrap (:16-29) resolve SCRIPT_DIR, read language/shell via grep|awk (default ja/bash).
2. venv preflight (:37-55) create venv + pip if missing; hard-exit on fail.
3. Source adapter (:58-63) `CLI_ADAPTER_LOADED` flag; hard-coded fallbacks if unloaded.
4. Roster (:65-71) get_ashigaru_ids() else literal ashigaru1..7.
5. Arg parse (:149-259): -s/--setup-only, -c/--clean, -k/--kessen (all workers Opus), -t/--terminal, --shogun-no-thinking, --auto-mode-on/--permission-mode, -S/--silent, -shell bash|zsh.
6. Banner (DISPLAY ASCII).
7. STEP1 teardown: kill-session multiagent + shogun.
8. STEP1.5 backup (--clean): if dashboard/queue contain cmd_ ids → logs/backup_<ts>/.
9. STEP2 queue (:376-454): ensure queue/tasks,reports; **inbox symlink** non-Darwin → `$HOME/.local/share/multi-agent-shogun/inbox` (WSL2 /mnt/c inotify gap); Darwin plain dir. --clean resets all task/report/inbox to idle.
10. STEP3 dashboard (:459-524, --clean): heredoc dashboard.md (ja vs ja+en).
11. STEP4 tmux gate.
12. STEP5 shogun session (:547-567): new-session -d -s shogun -n main (1 window). window-size latest + aggressive-resize. Set @agent_id "shogun".
13. PANE_BASE = show-options pane-base-index (0/1).
14. STEP5.1 grid (:575-674): new-session -s multiagent -n agents; 3×3 (9-pane) via 2 horiz + 3 vert/col. Arrays [karo]+[ashigaru×]+[gunshi]. Per pane: select-pane -T, set @agent_id/@model_name/@current_task, PS1. Border shows `@agent_id (@model_name) @current_task`.
15. STEP6 launch (:680-806, skip if --setup-only): validate default CLI; rm /tmp/shogun_idle_*. Per agent: cli_type=get_cli_type, cmd=build_cli_command, set @agent_cli, send-keys cmd then Enter (separate), set @model_name. --shogun-no-thinking mutates settings.yaml in place. -k forces ashigaru Opus (claude only).
16. STEP6.5 (:812-890): wait ≤30s for shogun cli_ready_pattern.
17. STEP6.6 watchers (:895-939): recreate inbox; pkill stale watchers; nohup inbox_watcher <agent> <pane> <cli> per agent (shogun escalation disabled).
18. STEP6.7.5/6.8: ntfy archive + listener only if ntfy_topic present.
19. STEP6.9 MCP health (:1023-1032): sleep 10; mcp_health_check.sh. **Calls undefined `log_error` (:1030-1031)** — only fires in failure arm.
20. STEP7-8: formation diagram, setup-only instructions, -t Windows Terminal tabs.

### tmux topology (PANE_BASE=0, column-major)
```
SESSION shogun → window 0 "main" → pane 0  @agent_id=shogun  Opus  default: claude --model opus --effort max <PERM>
SESSION multiagent (env DISPLAY_MODE) → window 0 "agents" (3×3):
  pane0 karo(red) sonnet | pane1-7 ashigaru1-7(blue) sonnet(-k→opus) | pane8 gunshi(yellow) opus(always)
  On-screen grid:
   ┌────────┬─────────┬─────────┐
   │ karo   │ashigaru3│ashigaru6│
   │ashigaru1│ashigaru4│ashigaru7│
   │ashigaru2│ashigaru5│ gunshi  │
   └────────┴─────────┴─────────┘
```
Per-pane options (data contract): @agent_id, @model_name, @current_task, @agent_cli. Pane addressing positional (`multiagent:agents.<base+i>`); rest of system reverse-looks-up @agent_id → **two independent SoT that must agree**.

**Attach aliases (first_setup:833-834) NOT plain tmux attach:** css/csm are shell *functions* creating a grouped throwaway session (shogun-$$/multi-$$) sharing base windows, `destroy-unattached on`, branch on `tput cols<80` → dedicated `mobile` window (multi-client/small-screen). dash runs viewer. `csst` advertised in help (:247) but first_setup never installs it (discrepancy).

### Interfaces & data contracts
**@agent_id contract (canonical self-id):** stamped once `tmux set-option -p -t <pane> @agent_id "<id>"` (shogun:564, grid:658). Agents self-identify: `tmux display-message -t "$TMUX_PANE" -p '#{@agent_id}'`. **Single source of role identity** (CLAUDE.md:67/83, every instructions/*.md), consumed by agent_status/switch_cli/ratelimit/session_start_hook/stop_hook_inbox/mcp_health_check/build_instructions + cli_adapter reverse-lookup. Values: shogun|karo|gunshi|ashigaru{1..N}. Rename = rewrite every set/get/reverse-lookup (B) AND every literal-match branch (C).

**settings.yaml schema — keys code actually READS (not the 4 shipped):**
| Key | Reader | Default if absent |
|-----|--------|-----|
| language | shutsujin:22 | ja |
| shell | shutsujin:28 | bash |
| ntfy_topic | shutsujin:1008 | listener skipped |
| cli.default | get_cli_type | claude |
| cli.agents.<id>.type | get_cli_type | →cli.default→claude |
| cli.agents.<id>.model | get_agent_model | role default |
| cli.agents.<id>.effort | get_agent_effort | "" |
| cli.agents.<id>.thinking | build_cli_command | ON |
| cli.agents.<id>.variant | opencode arm | none |
| cli.agents.<id>.env | env prefix | none |
| models.<id> | get_agent_model | role default |
| capability_tiers.<model>.{max_bloom,cost_group} | Bloom | tier6/unknown |

**Consequence of no `cli:`/`models:` block (verified):** system does NOT break — degrades to layered defaults. get_cli_type→claude. get_ashigaru_ids→ashigaru1..7. get_agent_model hard-coded role arms (:486-492: shogun→opus, karo→sonnet, gunshi→opus, ashigaru→sonnet). ntfy skipped, Bloom off. "Empty CLI fallback" = precisely **claude-everywhere fallback**; only empty string is copilot's deliberate no-default (:480-482). Real fragility: multi-CLI capability is invisible/inert until user hand-authors `cli.agents` — which exists in NO committed template (first_setup seeds :648-674 without it).

**projects.yaml:** `projects: [{id,name,path,priority,status}]`, `current_project: <id>`. Git-ignored; not consulted at launch.

**CLI command contract (build_cli_command:236-343):** see 6.3. Instruction routing get_instruction_file:347-374 → `instructions/[gen/][<cli>-]<role>.md`.

### Theme coupling
**(A) DISPLAY (translatable, no script greps):** banners/logs (出陣, ninja art, formation diagram), log tags 【報】【成】【戦】, all echo/help. Dashboard headers (:469/485/497/513): 🚨要対応, 🔄進行中, ✅本日の戦果, 🎯スキル化候補, 🛠️生成されたスキル, ⏸️待機中, ❓伺い事項. **Verified no script greps these** — but `🚨 要対応` is a **soft prompt-contract**: CLAUDE.md "Action Required Rule" tells agents to append into that exact section. Translatable IF generator (shutsujin) + agent updater prompts (instructions/*.md) change together.

**(B) IDENTIFIER (rename blast radius):** tmux session names `shogun`,`multiagent` (shutsujin:339-340/551-578, READMEs, css/csm, mcp_health_check:17); @agent_id values + pane targets (set :564/658; reverse-lookup cli_adapter:1369/1421 etc); filenames `queue/tasks/<id>.yaml`, `queue/reports/<id>_report.yaml`, `queue/inbox/<agent>.yaml`, `logs/inbox_watcher_<agent>.log`, `instructions/[gen/][<cli>-]<role>.md`, `.opencode/agents/<id>.md`, `memory/shogun_memory.jsonl` (first_setup:972), MEMORY.md; YAML keys cli.agents.<id>, models.<id>; shutsujin var/comment names (_shogun_cmd, SHOGUN_PROMPT, _karo_cli_type...).

**(C) LOGIC-COUPLING (role recovered from themed name = design bug):**
| file:line | matched | decides |
|-----------|---------|---------|
| cli_adapter.sh:353-362 | `case shogun)…karo)…gunshi)…ashigaru*)` | role → instruction file (unknown→return 1) |
| cli_adapter.sh:463-467 | shogun\|karo)…ashigaru*) | kimi default model by role |
| cli_adapter.sh:471-474 | case agent_id (cursor) | cursor default model |
| cli_adapter.sh:486-492 | shogun)opus karo)sonnet gunshi)opus ashigaru*)sonnet | **role → default model (core rank logic)** |
| cli_adapter.sh:1339 | `if not agent_id.startswith('ashigaru')` | worker filter |
| cli_adapter.sh:1348/1407/1458 | `int(x.replace('ashigaru',''))` | worker index sort |
| cli_adapter.sh:1406/1457 | `k.startswith('ashigaru')` | worker roster enumerate |
| first_setup.sh:746 | `k.startswith('ashigaru')` | count workers → scaffold N files |
| build_instructions.sh:370 | `agent_id.startswith('ashigaru')` | instruction gen branch |
| shutsujin:637 | `[[ "$_ai" == "gunshi" ]]` | force Opus for strategist |
| shutsujin:446/899 | `for agent in shogun karo $_ASHIGARU_IDS_STR gunshi` | roster enumeration |
| shutsujin:704/735/753/773/789 | hard-coded shogun…opus, karo…sonnet, ashigaru…sonnet, gunshi…opus | adapter-unloaded fallbacks |

**Headline bug:** theme word AND control flow are fused. `ashigaru` = display persona + filename token + tmux key + "is-a-worker/extract-index" substring. Can't re-theme to `staff` without editing logic in cli_adapter, build_instructions, first_setup, shutsujin. Rewrite: (a) mechanical rename, (b) **break coupling** — role/rank/worker-index = explicit config fields (`cli.agents.<id> = {role: worker, rank: 3, model: …}`), display name from separate theme table, agent_id = opaque key. Theme swap = data not code.

### Weak points / portability
1. **bash 3.2 vs 4+ (macOS default).** `${cli_type,,}` (cli_adapter:29), `declare -A` (ratelimit:52/334), BASH_VERSINFO guard (first_setup:384-394). `#!/usr/bin/env bash` → stock macOS /bin/bash 3.2 fails at runtime. first_setup only WARNS (no re-exec); shutsujin has NO version guard → can source cli_adapter and hit ${,,} directly. Rewrite: re-exec under bash 4+ on PATH, or remove bash-4 syntax (tr lowercase, case instead of declare -A).
2. **Missing `cli:` template** — multi-CLI/per-agent-model/Bloom dormant & undiscoverable; everything silently claude. Ship commented `cli:` template.
3. **cursor allow-list regression** (cli_adapter:22 then overwritten :23 drops cursor) → cursor user silently downgraded to claude. Duplicated header comment :6/7 same botched edit.
4. **log_error undefined** in shutsujin (:1030-1031); latent crash under set -e if MCP-health else runs.
5. **Fragile config parsing** — language/shell/ntfy_topic via grep|awk (breaks on inline comments/quoting) while adapter reads real YAML. Two parsers.
6. **Positional vs @agent_id dual truth** — launch positional, rest reverse-lookup @agent_id; split failure → silent desync.
7. **send-keys command injection** — commands built as strings + send-keys (:722/741/763/779/795), `cd "$(pwd)"` in PS1; spaces/quotes in install path corrupt typed command. Adapter mitigates with shlex.quote for prompts/env only.
8. **In-place mutation of settings.yaml at launch** — --shogun-no-thinking rewrites config via embedded Python (:711-717) instead of runtime flag.
9. Stale comments/labels (ashigaru1-8/9名, fixed banner, csst advertised-not-installed).
10. **Manual first-run steps** — source SHELL_RC, OAuth login, Bypass-Permissions approval, macOS brew bash/coreutils/fswatch/flock all manual. `curl|bash` for nvm (:239) + claude installer (:522) — supply-chain exposure.
11. **WSL hardcoding leaks** — inbox-symlink (:382-388), .wslconfig, wt.exe/wslpath/cmd.exe gated but interleaved with portable logic; Darwin = parallel branches not abstraction.

### Rewrite recommendations
**Preserve:** two-session split (orchestrator ceo isolated from worker grid multiagent) + 3×3 grid + pane-base-aware addressing; **@agent_id self-id contract verbatim** (only values change: staff3/manager/advisor/ceo); stamp @agent_id/@model_name/@agent_cli/@current_task per pane; adapter layering (per-agent cli_type/model/effort/thinking + role defaults); CLI command builders; instruction-file routing; inbox→Linux-FS symlink for WSL2; per-agent watcher spawn; codex-only MCP health; ntfy gating; --clean backup-then-reset; css/csm grouped-throwaway + mobile-window.

**Redesign:** (1) **Decouple theme from logic (central fix)** — explicit registry `{id, role∈{ceo,manager,advisor,worker}, index, model, cli, display_name}`; derive instruction file/default model/roster/is-worker/index from role/index never substring. เจ้าสัว theme in one display table; rename = pure data. Eliminates every C-row. (2) Robust identity — stamp @agent_role/@agent_index too; assert positional map == @agent_id map post-launch, fail loud. (3) Robust config — ship complete commented settings.yaml incl `cli:`; single YAML reader (drop grep|awk); validate on launch (unknown cli_type/missing model/allow-list) + clear error not silent claude-fallback; fix cursor allow-list. (4) Portability — bash-version-safe (re-exec ≥4 or remove ${,,}/declare -A); define log_error; printf %q every interpolated path; platform-abstraction (watcher/timeout/sed/inbox). (5) No launch-time config mutation — --no-thinking as runtime flag. (6) Installer hygiene — pin/checksum curl|bash, auto-install macOS deps, idempotent re-runnable steps.
