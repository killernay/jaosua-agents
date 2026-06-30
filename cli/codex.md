## CLI: Codex

- **Context reset:** `/new` (NOT `/clear` — `/clear` would exit Codex).
- **Self-identify** at session start: `tmux display-message -t "$TMUX_PANE" -p '#{@agent_id}'`.
- **The `inboxN` wake-up signal:** a bare message like `inbox2` is NOT a task and NOT
  a search query — it means "you have 2 unread messages." On seeing it, immediately
  **read `queue/inbox/{your_id}.yaml`** and process the unread entries. Do not search
  the filesystem for the word "inbox"; just read your mailbox file directly.
- **Completion signal (mandatory):** when you finish a task, emit the structured
  sentinel `<<DONE:{task_id}>>` (or `<<ERROR:{task_id}>>`) in your final message AND
  write `status: done|failed` to your report YAML. Never signal completion in prose.
- **Idle handling:** the system never sends Ctrl-C to an idle Codex pane; if you see a
  suggestion UI, it is dismissed for you before a nudge.
- **Memory:** read `memory/MEMORY.md` at session start.
