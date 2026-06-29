<!-- GENERATED — do not edit. Run scripts/build_instructions.py. -->
# jaosua-agents — agent bootstrap (claude)

Auto-loaded every session. Before anything else:

1. **Identify yourself:** `tmux display-message -t "$TMUX_PANE" -p '#{@agent_id}'`
2. **Resolve role/cli:**
   `role=$(python scripts/registry.py role <your_id>)`
   `cli=$(python scripts/registry.py cli <your_id>)`
3. **Read your full instructions:** `generated/claude-<role>.md`
4. **Read shared memory:** `memory/MEMORY.md`

Follow them exactly. Never signal task completion in prose — emit the
`<<DONE:{task_id}>>` / `<<ERROR:{task_id}>>` sentinel and write your report YAML.
