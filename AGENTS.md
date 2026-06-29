<!-- GENERATED — do not edit. Run scripts/build_instructions.py. -->
# jaosua-agents — agent bootstrap (codex)

Auto-loaded every session. Before anything else (all three identifiers are stamped
on your tmux pane by the launcher — no Python or tools needed):

1. **Identify yourself:**
   `id=$(tmux display-message -t "$TMUX_PANE" -p '#{@agent_id}')`
   `role=$(tmux display-message -t "$TMUX_PANE" -p '#{@agent_role}')`
   `cli=$(tmux display-message -t "$TMUX_PANE" -p '#{@agent_cli}')`
2. **Read your full instructions:** `generated/<cli>-<role>.md`  (for you: `generated/codex-$role.md`)
3. **Read shared memory:** `memory/MEMORY.md`

Follow them exactly. Never signal task completion in prose — emit the
`<<DONE:{task_id}>>` / `<<ERROR:{task_id}>>` sentinel and write your report YAML.
