## CLI Adapter & Multi-CLI Abstraction

Reusable core: a Bash-level abstraction letting one orchestrator drive 7 agentic CLIs (Claude Code, Codex, Copilot, Kimi, OpenCode, Cursor, Antigravity) interchangeably over tmux. Every higher layer (startup, inbox delivery, runtime switch, ratelimit) consumes this instead of branching on CLI names. Contract: "given agent_id, tell me how to launch / reset / switch-model / where its instruction file lives." Contract is sound; implementation carries a half-finished cursor→antigravity migration + portability/scraping landmines.

### Files
| File | Lines | Role |
|------|------|------|
| `lib/cli_adapter.sh` | 1468 | Abstraction layer: type resolution, command construction, model/effort/instruction resolution, availability checks + a Bloom/model-routing subsystem (644-1289) + agent-finding (1291-1468). |
| `scripts/switch_cli.sh` | 545 | Runtime CLI/model/effort/variant switch: edits settings.yaml, `/exit`, waits prompt, relaunch via build_cli_command, updates pane metadata. |
| `scripts/ratelimit_check.sh` | 613 | Per-CLI quota monitor: scrapes Claude OAuth API + stats-cache, Codex /status TUI + log, opencode stats. |
| `lib/agent_registry.sh` | 126 | Source-of-truth "who exists": agent list + tmux pane mapping. Parses cli.agents from settings.yaml, falls back to hardcoded formation. |
| `config/opencode-permissions.yaml` | 139 | Role→file permission matrix for build_instructions.sh → .opencode/agents/*.md frontmatter. Not runtime. |
| `config/opencode-tui.json` | 8 | Pinned OpenCode TUI keybinds (session_interrupt: escape, input_clear: ctrl+c,ctrl+u, app_exit: none) so tmux automation sees stable keys. |

NOTE: live `config/settings.yaml` is 25 lines with **no `cli:` block** — system runs on agent_registry defaults + per-CLI default-model logic. `cli.agents` schema exercised only by test fixtures.

### The CLI contract (table)
Launch from `build_cli_command()` (cli_adapter.sh:236-343). Reset/model-switch/send-keys from inbox_watcher.sh:548-640 + switch_cli.sh:329-363.

| CLI | Launch | Reset-context | Model-switch | Send-keys (reset) | Ready detect | Ratelimit signal |
|-----|--------|---------------|--------------|-------------------|--------------|------------------|
| **claude** | `[MAX_THINKING_TOKENS=0 ]claude [--model M][--effort E] --dangerously-skip-permissions` | `/clear` | **full** (/model passthrough) | C-c→.5→/clear→1.0→Enter→startup re-nudge | generic shell-prompt | OAuth `GET /api/oauth/usage` (5h/7d) + `~/.claude/stats-cache.json` |
| **codex** | `codex [--model M] --search --dangerously-bypass-approvals-and-sandbox --no-alt-screen` | `/new` (/clear would EXIT codex) | **limited** (same-CLI; /model skipped) | x(dismiss)→C-u→/new→Enter→3s→startup. **Never C-c** (exits when idle) | `>_ OpenAI Codex` banner | `/status` TUI scrape + log `token_limit_reached=true` |
| **copilot** | `copilot --yolo [--model M]` | `/clear`→actually **C-c + relaunch** `copilot --yolo` | **none** | C-c→2s→`copilot --yolo`→Enter→3s | generic | none |
| **kimi** | `kimi --yolo [--model M]` | `/clear` | **none** | C-c→/clear→Enter | generic | none |
| **opencode** | `[envprefix ]OPENCODE_AGENT_ID=<id> OPENCODE_TUI_CONFIG=<path> opencode [--model prov/M] --agent <id|id-runtime>` | `/new` | **none/restart-only** | C-u→/new→Enter→3s (no C-c) | blank-pane tolerated cold start | `opencode stats` (unparsed) |
| **cursor** | `cursor-agent\|agent --yolo [--model M]` (binary auto-detect) | `/new-chat`; exit `/quit` | **full** | /new-chat→Enter→3s | generic | none — BUT rejected by validation gate (bug) |
| **antigravity** (alias gemini, agy) | `agy --dangerously-skip-permissions [--model M]` (skip model when auto/default) | `/clear` | **restart-only** | C-c→/clear→Enter | generic | none |

Generic ready-detection: `wait_for_shell_prompt` greps last 3 non-blank lines for `[\$%#❯►] *$` or `bye|goodbye|exiting|exit`, max 15s then proceeds (switch_cli.sh:382,388).

### Behavior & control flow
- **`get_cli_type(agent_id)`** (173-231): inline Python via `.venv/bin/python3`: `cli.agents.{id}.type`→`cli.agents.{id}` (string)→`cli.default`→literal `"claude"`. Python `allowed` tuple **includes cursor** (:183). Re-normalized in bash (:223), validated vs `CLI_ADAPTER_ALLOWED_CLIS` (:224). Silent fallback to claude on any exception/empty/invalid (`[WARN] Invalid CLI type` to stderr, exit 0 — **never fails loud**).
- **`_cli_adapter_normalize_cli_type`** (27-34): lowercases via `${cli_type,,}` (:29, **bash 4+**), maps gemini|agy→antigravity. Called by is_valid_cli:160, get_cli_type:223, get_instruction_file:351, validate_cli_availability:381, switch_cli.sh:471.
- **`build_cli_command`** (236-343): get_cli_type + get_agent_model + get_agent_effort + thinking flag. thinking:false (claude) prepends `MAX_THINKING_TOKENS=0`. Codex-only positional startup prompt. Unknown CLI → `claude --dangerously-skip-permissions`.
- **Switch flow** (switch_cli.sh:419-545): parse→validate→resolve_pane (dynamic @agent_id over multiagent:agents.*, fallback formation)→infer type from model→update_settings_yaml (line-surgical python edit preserving comments; falls back to yaml.dump)→opencode sync_opencode_agent_frontmatter (.opencode/agents/<id>-runtime.md)→send_exit (per-CLI)→wait_for_shell_prompt→send new cmd→update_pane_metadata (@agent_cli,@model_name,title).
- **model_switch (runtime, no restart)**: Karo writes inbox `type: model_switch` content `/model <name>`; inbox_watcher validates `^/model\s+\S`; send_cli_command sends only for claude/cursor (full), skips codex/copilot/kimi/opencode/antigravity. Heavier `cli_restart` → switch_cli.sh full relaunch.
- **ratelimit_check.sh**: build ALL_AGENTS from get_ashigaru_ids→scan panes for @agent_cli/@model_name→bucket claude/codex/opencode/other→collect (Claude OAuth API + stats-cache; Codex zoom-capture /status + log grep; OpenCode passthrough). Detection = output string-matching, **no structured quota**. Action = **display/warn only** (Status: WARNING|CRITICAL); no auto failover/pause.

### Interfaces & data contracts
Public fns (cli_adapter.sh, all print stdout, fallback-on-error never set-e-fatal): get_cli_type, build_cli_command, get_instruction_file, validate_cli_availability, get_agent_model, get_agent_effort(→low|medium|high|xhigh|max|""), get_model_display_name, get_startup_prompt/_arg (codex only), normalize_opencode_model(→prov/model). Bloom routing (644-1289): get_capability_tier, get_cost_group, get_recommended_model(bloom 1-6), needs_model_switch, can_model_switch(→full|limited|none), get_bloom_routing(→auto|manual|off), validate_gunshi_analysis, find_agent_for_model, get_ashigaru_ids.

**Instruction-file mapping** (get_instruction_file:364-373) — IDENTIFIER blast radius: claude→`instructions/<role>.md`, codex→`instructions/codex-<role>.md`, copilot→`.github/copilot-instructions-<role>.md`, kimi/opencode/cursor/antigravity→`instructions/generated/<cli>-<role>.md`.

**Registry schema** (settings.yaml, optional):
```yaml
cli:
  default: claude
  agents:
    <agent_id>:
      type:   claude|codex|copilot|kimi|opencode|cursor|antigravity|gemini|agy
      model:  sonnet|opus|claude-opus-4-8|gpt-5.3-codex|openai/gpt-5.4-mini|k2.5|auto
      effort: low|medium|high|xhigh|max   # claude --effort
      thinking: true|false                 # false→MAX_THINKING_TOKENS=0
      variant: xhigh|high|max|minimal      # opencode reasoning variant
      env: {KEY: VALUE}                    # command prefix (opencode), shlex-quoted
  validation: {fallback: claude, strict: false}   # ⚠ DEAD CONFIG — zero consumers
```
`cli.agents.{id}` may be a bare string. agent_registry treats parsed list as formation only if it contains `karo` (:80); else hardcoded defaults (shogun, karo, ashigaru1-7, gunshi). **`cli.validation` never read — aspirational, do NOT reimplement faithfully.**

Env/tmux: inputs CLI_ADAPTER_SETTINGS, CLI_ADAPTER_PROJECT_ROOT, PERMISSION_FLAG, AGENT_REGISTRY_SETTINGS, CLI_TYPE. Injected: MAX_THINKING_TOKENS, OPENCODE_AGENT_ID, OPENCODE_TUI_CONFIG, per-agent env: prefix. Pane options (runtime state): `@agent_id` (identity SoT for pane↔agent), `@agent_cli`, `@model_name`, `@pane_base`. Hard dep on `.venv/bin/python3` + PyYAML for EVERY config read.

Registry API: agent_registry_agents, agent_registry_multiagent_agents (drops shogun), agent_registry_pane_for_agent (shogun→shogun:main.0, else multiagent:agents.N), agent_registry_read_agents_from_settings (awk parser by indentation).

### Theme coupling
**(C) LOGIC-COUPLING (central design bug):**
- cli_adapter.sh:353-362 — get_instruction_file `case shogun|karo|gunshi|ashigaru*)` derives **role from themed id prefix**. Rename → silent role-resolution failure.
- :486-492 — get_agent_model default-model case on shogun|karo|gunshi|ashigaru*.
- :1339 `if not agent_id.startswith('ashigaru')`; :1348,1407,1457 `int(x.replace('ashigaru',''))`/startswith (id parse/sort).
- agent_registry.sh:80 formation only if contains `"karo"`; :85,:120 special-case `"shogun"`.
- ratelimit_check.sh:45 ALL_AGENTS hardcoded; :56 shogun→shogun:main; :543 `num=${agent#ashigaru}`; :531 `printf "ashigaru1-%d"`.
- inbox_watcher.sh:527 `[ "$AGENT_ID" = "shogun" ]` suppresses keystroke injection (safety keyed on themed string).

**(B) IDENTIFIER (rename blast radius, paths not branch logic):** instruction-file templates 354-371; agent_registry.sh:12-22 hardcoded formation; opencode-permissions.yaml:20,51,82,110 roles {shogun,karo,ashigaru,gunshi}; switch_cli.sh examples + `<id>-runtime.md`.

**(A) DISPLAY:** Japanese comments/logs throughout; @model_name pane titles. NOTE: ratelimit_check.sh string-matching is theme-neutral (scrapes English vendor TUIs) — fragile but not Japanese-coupled.

### Weak points / tech debt
1. **Incomplete cursor→antigravity migration (active bug).** CLI_ADAPTER_ALLOWED_CLIS assigned at :22 (incl cursor) then **overwritten :23** (drops cursor, adds antigravity). So is_valid_cli "cursor"→1, get_cli_type rejects Python-approved cursor → `[WARN] Invalid CLI type 'cursor'` → **falls back to claude**. Yet cursor fully supported in build_cli_command:317, validate_cli_availability:413, get_agent_model:469, can_model_switch:980, inbox_watcher. **Cursor unreachable via config.** Also switch_cli.sh:466 rejects --type cursor.
2. **bash 3.2 `${cli_type,,}` landmine** (normalize:29). macOS /bin/bash 3.2 → `bad substitution` → empty output → every agent resolves to claude with `Invalid CLI type ''`. Latent because env-bash shebang usually picks Homebrew bash 5; breaks under /bin/bash.
3. **Python-shell coupling.** ~15 `.venv/bin/python3` + PyYAML heredoc invocations; slow (subprocess per lookup); **silent hard-fail to defaults if .venv/PyYAML missing** → agents all become claude.
4. **Fragile vendor-TUI scraping** (ratelimit): no structured quota; scrapes capture-pane; **sends /status keystrokes into live pane** (observation mutates state); toggles zoom; advisory only.
5. **Silent fallbacks violate fail-loud** — typo'd type: → claude, no error.
6. **Reset/model-switch knowledge duplicated across 3 layers** (can_model_switch vs inbox_watcher:548-640 vs switch_cli.sh:329-363) — already diverge on cursor.
7. **update_settings_yaml hand-rolled line-surgical YAML editor** (switch_cli.sh:159-239) — brittle, falls back to comment-destroying yaml.dump.

### Rewrite recommendations
**Make it a real plugin interface.** Replace scattered `case "$cli_type"` ladders with **one declarative per-CLI descriptor** carrying: launch_template, reset_cmd, model_switch (full|same-cli|restart|none), exit_sequence, send_keys_profile (tolerates C-c? needs suggest-UI dismissal? gaps), ready_pattern, ratelimit_probe, instruction_path_template. Adding CLI #8 = one record, zero code edits. Kills weak points 1 & 6 structurally.

**Decouple role from identity (fixes central theme bug).** Make `role` and `cli` explicit registry fields; never parse ashigaru*/karo/shogun to infer role/pool/pane. Registry = single SoT (who exists, role, pane, CLI) → re-theming = data change. Replace "contains karo ⇒ formation" heuristic with explicit `formation: true`/schema version.

**Preserve:** agent_id-centric contract + @agent_id dynamic pane lookup; per-CLI reset semantics; Codex never-C-c-when-idle + suggest-UI dismissal; OpenCode --agent + pinned OPENCODE_TUI_CONFIG + runtime-frontmatter variant sync; busy-guard before /clear; gemini/agy→antigravity aliasing; Claude OAuth-usage API (the one structured signal).

**Redesign:** (a) drop Python-per-read — load settings.yaml once into env/assoc array or single resolver process; fail loud on malformed config. (b) bash-3.2-safe lowercasing (`tr '[:upper:]' '[:lower:]'`) or pin shebang + startup bash-version assert. (c) typed ratelimit_probe interface; TUI-scrape = labeled last-resort; NEW: let monitor trigger an **action** (pause assignment / failover to idle agent on different quota) not just print WARNING. (d) replace hand-rolled YAML editor with ruamel.yaml or store mutable runtime overrides in a separate state file so settings.yaml stays human-owned. (e) remove or implement `cli.validation` (dead config).
