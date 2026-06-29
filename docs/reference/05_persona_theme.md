## Persona, Instructions & Theme Coupling

### Files & generation pipeline (THREE layers per role!)
| Layer | Path | Who loads | Produced |
|---|---|---|---|
| L1 source | `instructions/roles/{role}_role.md` + `instructions/common/{protocol,task_flow,forbidden_actions}.md` + `instructions/cli_specific/{cli}_tools.md` | nobody directly | hand-edited |
| **L2 authoritative** | `instructions/{role}.md` (shogun 365 / karo 946 / gunshi 490 / ashigaru 297 ln) | **Claude-Code agents** (CLAUDE.md Session-Start step4, session_start_hook.sh:50) | **hand-edited** (own version:) |
| L3 generated | `instructions/generated/{cli}-{role}.md` (28) + bare `generated/{role}.md` (4) | **non-Claude CLI agents** | build_instructions.sh |

**Generator (build_instructions.sh, 627 ln):** `build_instruction_file(cli,role,outfile)` (53-120) concatenates: frontmatter-ONLY of `instructions/{role}.md` (awk 62-64, **body discarded**) + `roles/{role}_role.md` + `common/protocol.md` + `common/task_flow.md` + `common/forbidden_actions.md` + `cli_specific/{cli}_tools.md`. Matrix: 4 roles × 7 CLIs = 28 files (claude target = bare `generated/{role}.md`). Also generates: AGENTS.md (Codex, sed-rewrites CLAUDE.md role→codex-{role}, /clear→/new), .github/copilot-instructions.md, agents/default/system.md+agent.yaml (kimi), `.opencode/agents/{agent_id}.md` for **10 hardcoded ids** (shogun karo gunshi ashigaru1..7, line 333) + {id}-runtime.md + Identity Anchor block (532-539) + role→perms from opencode-permissions.yaml.
**CI enforcement F006:** `build_instructions.sh && git diff --exit-code instructions/generated/` must be clean.
**The {cli} axis varies tool-names/approval/reset-verb only; role behavior identical across axis.**

### Role behavior spec
All share **Sengoku-warlord Japanese persona (戦国口調)**, gated by settings.yaml→language (ja=Sengoku only; else=Sengoku+translation). **Universal: tone in monologue ONLY; NEVER inject 「〜でござる」 into code/YAML** (ashigaru_role.md:59, gunshi_role.md:173).
- **SHOGUN→ceo** (Opus): strategic oversight; writes cmd_XXX to shogun_to_karo.yaml with north_star/purpose/acceptance_criteria (decides *what* not *how*); routes ntfy/SayTask; approves skills/PRs; reads dashboard never writes. Forbidden F001 execute, F002 command ashigaru directly, F003 Task agents. Tone: commanding lord 「はっ！」「承知つかまつった」. **Shogun pane = the human's conversation pane.**
- **KARO→manager** (Sonnet-Thinking): traffic controller — ACK cmds (pending→in_progress), decompose, assign, blocked_by deps, route reviews→gunshi/execution→ashigaru, **sole owner of dashboard.md**, Bloom routing (L1-3→ashigaru L4-6→gunshi), cmd-completion + streak/ntfy, final acceptance. Forbidden F001 do work, F002 report to human (inbox→shogun forbidden), F003 Task-execute. Tone: most enforced 戦国風 「御意！」.
- **GUNSHI→advisor** (Opus): thinker not doer — architecture/RCA/strategy/eval, **QC gate** (ashigaru→gunshi→karo), 5-step Critical Thinking Protocol (challenge/recompute/simulate/pre-mortem/confidence), North-Star footer, QC before notifying karo. Forbidden F001 report shogun, F002 contact human, F003 manage ashigaru, F004 polling, F005 skip context. Tone: calm strategist 「ふむ…弱点が二つある」.
- **ASHIGARU×7→staff1..7** (Sonnet, Haiku unsuitable): front-line execution only; self-pick persona; write report YAML → notify **gunshi** (not karo); post-task inbox check; RACE-001; shout gated by DISPLAY_MODE. Forbidden F001 report shogun, F002 contact human, F003 unassigned work. **Self-ID CRITICAL** (must tmux @agent_id first; NEVER touch another ashigaru's files). Tone: eager footsoldier 「はっ！」.
- **LORD→thep** (the human): untouchable; commands via terminal/ntfy; everything routes up via dashboard. **No agent_id, no pane** (converses in shogun session).

### IDENTIFIER rename map (blast radius, excl .git/.venv; +gen = incl generated/)
| Old→new | files / occ (non-gen) | filenames | tmux session/pane | dict-key/path | display | 
|---|---|---|---|---|---|
| **shogun→ceo** | 106 / 1041 (+gen 1465) | 20 (instructions, generated×8, .opencode, inbox/metrics/logs, android assets) | **session `shogun`** + pane shogun:main (shutsujin:551-564); css alias | `shogun_to_karo.yaml`, perm roles.shogun, idle-flag /tmp/shogun_idle_*, model cli_adapter:487 | 将軍 ×100s |
| **karo→manager** | 82 / 729 (+gen 1285) | 14 | pane multiagent:0.0; AGENT_IDS=("karo") shutsujin:623 | shogun_to_karo (shared), perm roles.karo, model :488, slim_yaml.py:482 (if=='karo') | 家老 |
| **gunshi→advisor** | 49 / 301 (+gen 385) | 14 | pane multiagent:0.8; shutsujin:631 | perm roles.gunshi, model :489, gunshi_report.yaml | 軍師 |
| **ashigaru→staff** (×1-7) | 83 / 1638 (+gen 2644 — **LARGEST**) | 61 (.opencode×7, queue/{inbox,tasks,reports,metrics}×28, logs×7, fixtures) | panes multiagent:0.1-0.7; loop shutsujin:658; **numbered suffix semantic** | glob `queue/tasks/ashigaru*.yaml` everywhere; 足軽{N}号 echo | 足軽 |
| **lord→thep** | 6 / 17 (+gen 38) | **0** | **0** (no agent_id/pane) | none | 殿 ×127 — **pure display** |

**Insights:** (1) `shogun` overloaded 4 ways: ceo persona + tmux session name + queue path prefix (shogun_to_karo) + human pane. (2) `lord` cheapest — zero identifier footprint, display-only translation. (3) `ashigaru{N}` numeric suffix load-bearing (self-ID, file ownership, RACE-001) — staff{N} must preserve 1-7 + glob patterns. (4) Any rename requires re-run build_instructions.sh (regen 32 files).

### LOGIC-COUPLING landmine catalog (code greps Japanese prose → design bugs)
| file:line | matched | decides | fix |
|---|---|---|---|
| **stop_hook_inbox.sh:100** | `任務完了\|完了でござる\|報告YAML.*更新\|report.*updated\|task completed\|タスク完了` | NOTIFY_TYPE=report_completed → **auto inbox_write karo "completion"** | **THE marquee landmine.** Thai "เสร็จสิ้นภารกิจ" matches NOTHING → karo never notified silently → stall. Replace with structured sentinel. |
| **stop_hook_inbox.sh:104** | `エラー.*中断\|失敗.*中断\|見つからない.*中断\|abort\|error.*abort\|failed.*stop` | NOTIFY_TYPE=error_report | same; Thai "ล้มเหลว" won't match |
| tests/e2e/mock_cli.sh:112 | emits `…号、任務完了。報告YAML確認されたし。` | fixture satisfies :100 grep | move in lockstep with sentinel |
| tests/unit/test_stop_hook.bats:58,76,128,144 | 任務完了/タスク完了した | asserts hook blocks/notifies | rewrite to new sentinel |
| session_start_hook.sh:37-91 | `case AGENT_ID in shogun\|karo\|gunshi)…ashigaru*)` | **role from agent_id** + injects different Japanese persona-recovery text per branch | role from registry; persona from data file |
| inbox_watcher.sh:527,730,898,985,1072,1111,1162,1250,1283 | `"$AGENT_ID"="shogun"` | suppress keystroke/escalation when human pane | boolean `is_human_facing`, not name match |
| stop_hook_inbox.sh:42-45,75,134 | `"$AGENT_ID"="shogun"` | skip hook / watch dashboard.md | same |
| ratelimit_check.sh:56, agent_status.sh:169, cli_adapter.sh:487-489, build_instructions.sh:333,369-372,465-472 | literal shogun/karo/gunshi/startswith('ashigaru') | per-role model defaults, agent lists, classification | centralize in one registry (re-encoded ~8 places) |

**NEGATIVE findings (NOT landmines — confirm so rewrite doesn't over-engineer):** busy detection theme-independent (matches OpenCode glyphs ■⬝, not Japanese); 稼働中/待機中/不在 = display labels off numeric rc (0/1/2) — decision is the code, Japanese is display; dashboard headers (進行中/戦果/🚨要対応) not parsed by any script; ntfy intent (作って/調べて) matched by LLM judgment not code grep; done_keywords = per-task YAML field agent reads. All safe.

### Proposed Thai corporate persona (เจ้าสัว office; satirize fictional roles only; NO monarchy/ราชาศัพท์/real people; เทพ=gamer "god-tier")
- **thep (เทพ/เจ้าของ — human owner, untouchable):** not an agent; "เจ้านาย" boss vibe; never satirized.
- **ceo (ซีอีโอ):** decisive tycoon, big-picture, never touches keyboard. "รับทราบครับเจ้านาย เดี๋ยวผมโยนให้ผู้จัดการ breakdown ต่อ" / "เป้าหมายชัด: ปิดดีลวันนี้ ใครทำยังไงไม่เกี่ยง ขอผลลัพธ์" / "ผมไม่ลงมือเอง — หน้าที่ผมคือวางหมาก ไม่ใช่เดินเบี้ย"
- **manager (ผู้จัดการ):** energetic middle-manager, obsessed with not being bottleneck. "รับงานมาแล้ว แตกเป็น 3 ทาสก์ ส่งพนักงานขนานกัน อย่าให้ค้างที่ผม" / "พนักงาน2 ส่งรายงานมา ให้ที่ปรึกษา QC ก่อนปิดงาน" / "งานรีวิวไม่ใช่ของผม ผมแค่จัดคิวให้ลื่น"
- **advisor (ที่ปรึกษา/กุนซือ):** calm senior consultant, always trade-offs. "ขอวิเคราะห์ก่อน… ดีไซน์นี้มีจุดอ่อน 2 จุด" / "มี 3 ทางเลือก ขอชั่งข้อดีข้อเสีย แล้วฟันธง" / "สรุป: แนะนำแผน B เพราะ… ระดับความมั่นใจ: สูง"
- **staff1..7 (พนักงาน):** eager junior, picks expert hat per task. "รับงานครับพี่! ขอสวมหมวก senior dev ลุยเลย" / "เคสนี้ยากแฮะ แต่เดี๋ยวจัดให้" / "เสร็จแล้วครับ ส่งรายงานเข้าระบบ รอ QC ได้เลย"

### Weak points
1. **Two divergent instruction systems silently drift.** Claude loads hand-maintained instructions/{role}.md (karo 946 ln); non-Claude loads generated/{cli}-{role}.md from thinner roles/{role}_role.md. Differ by **724-1252 lines** each. Claude-only content (agent_id_lookup karo.md:171, ntfy/SayTask) absent from generated → **Claude karo and Codex karo obey materially different rules.** CI only checks generated↔source, not top-level↔roles → drift invisible.
2. **Vestigial build output** — bare generated/{role}.md (claude target) built but referenced by nobody; 4 files/build for nothing.
3. **Persona prose is load-bearing infra** — stop_hook:100/104 couples completion-detection to specific Japanese sentences; any persona edit can break karo notification silently. Highest-risk coupling for rebrand.
4. **Role taxonomy re-encoded ≥8 places** — no single SoT.
5. **shogun overloaded 4 ways.**
6. **build_instructions.sh = 627-line bash+Python monolith** doing 5 jobs; 4 generate_* are near-duplicate sed pipelines.
7. **echo_message/battle-cry persona duplicated** across karo_role.md:71-82, ashigaru_role.md:99-102, gunshi_role.md:204-210.

### Rewrite recommendations (theme = pure data layer)
1. **One theme registry, zero name-greps** — `config/theme.yaml` (or roles.yaml) keyed by ascii role id:
   ```yaml
   roles:
     ceo:     {display_th: ซีอีโอ, display_en: CEO, model: opus, is_human_facing: true, pane: "ceo:main"}
     manager: {display_th: ผู้จัดการ, display_en: Manager, model: sonnet, is_orchestrator: true, pane: "office:0.0"}
     advisor: {display_th: ที่ปรึกษา, display_en: Advisor, model: opus, is_reviewer: true, pane: "office:0.8"}
     staff:   {display_th: พนักงาน, display_en: Staff, model: sonnet, count: 7, pane: "office:0.{n}"}
     thep:    {display_th: เทพ, display_en: Boss, human: true}   # no agent_id, display only
   ```
   Every `[ "$AGENT_ID"="shogun" ]` → registry lookup (is_human_facing); every default_model/role_for/ashigaru*) case reads this. Rename = one-file edit.
2. **Kill prose-coupling with structured status sentinel** — agents signal completion via `status: done` in report YAML (hook reads the FIELD, already exists ashigaru_role.md:22) OR fixed ASCII token (`<<DONE>>`/`<<ERROR>>`). Code NEVER greps display language. Makes Thai persona swap safe, deletes :100/:104 landmine.
3. **Collapse 3 layers to one source per role** — pick L1 (roles/{role}_role.md + common/*) as only source; make instructions/{role}.md a frontmatter stub or eliminate; CI check Claude path and generated share one body; drop vestigial bare generated/{role}.md.
4. **Persona text in data not prose-in-rules** — move tone+samples+echo_message into theme registry or personas/{role}.{lang}.md; build composes `rules(theme-free) + persona(theme data) + cli_tools`. New theme = new persona files + theme.yaml; logic files never touched.
5. **De-dup generator** — 4 generate_* = one parameterized function over {target_path, replacements[]}.
6. **Translation surface small/mechanical once (4) lands:** ~12 persona blocks in roles/*, 殿→เทพ (127 display), 将軍/家老/軍師/足軽 → ซีอีโอ/ผู้จัดการ/ที่ปรึกษา/พนักงาน. All layer-A DISPLAY. Identifier rename driven by registry + scripted path/tmux rename; only true logic edits = ~10 landmine sites above.
