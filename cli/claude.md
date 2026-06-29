## CLI: Claude Code

- **Context reset:** `/clear`.
- **Self-identify** at session start: `tmux display-message -t "$TMUX_PANE" -p '#{@agent_id}'`.
- **Completion signal (mandatory):** when you finish a task, emit the structured
  sentinel `<<DONE:{task_id}>>` (or `<<ERROR:{task_id}>>`) in your final message AND
  write `status: done|failed` to your report YAML. Never signal completion in prose —
  the stop hook only reads the sentinel.
- **Sub-agents:** the Task tool is available but governed by your role's forbidden
  actions (workers and the manager must not use it to execute assigned work).
- **Memory:** read `memory/MEMORY.md` at session start.
