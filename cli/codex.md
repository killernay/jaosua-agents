## CLI: Codex

- **Context reset:** `/new` (NOT `/clear` — `/clear` would exit Codex).
- **Self-identify** at session start: `tmux display-message -t "$TMUX_PANE" -p '#{@agent_id}'`.
- **Completion signal (mandatory):** when you finish a task, emit the structured
  sentinel `<<DONE:{task_id}>>` (or `<<ERROR:{task_id}>>`) in your final message AND
  write `status: done|failed` to your report YAML. Never signal completion in prose.
- **Idle handling:** the system never sends Ctrl-C to an idle Codex pane; if you see a
  suggestion UI, it is dismissed for you before a nudge.
- **Memory:** read `memory/MEMORY.md` at session start.
