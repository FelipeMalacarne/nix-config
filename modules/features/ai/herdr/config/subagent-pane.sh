# Mirrors each subagent of this Claude Code pane in its own pane of the
# workspace's "subagents" tab. SubagentStart opens the pane, the subagent's
# first tool call on a path inside a Herdr worktree moves it into that
# worktree's workspace, and SubagentStop closes it. A tab closes with its
# last pane.
[ "${HERDR_ENV:-}" = 1 ] || exit 0
input=$(cat)
agent_id=$(jq -r '.agent_id // empty' <<<"$input")
[ -n "$agent_id" ] || exit 0
state=${XDG_RUNTIME_DIR:-/tmp}/herdr-subagents
mkdir -p "$state"
# Subagents start in parallel; one lock keeps them from opening a tab each.
exec 9>"$state/.lock"
flock 9

case "$1" in
start)
  parent=$(jq -r .transcript_path <<<"$input")
  transcript=${parent%.jsonl}/subagents/agent-$agent_id.jsonl
  workspace=$(herdr pane current --current | jq -r .result.pane.workspace_id)
  tab=$(herdr tab list --workspace "$workspace" |
    jq -r 'first(.result.tabs[] | select(.label == "subagents") | .tab_id) // empty')
  if [ -z "$tab" ]; then
    pane=$(herdr tab create --workspace "$workspace" --label subagents --no-focus |
      jq -r .result.root_pane.pane_id)
  else
    # Split the largest pane along its longer side, so the panes tile. A cell
    # is about twice as tall as it is wide.
    some_pane=$(herdr pane list --workspace "$workspace" |
      jq -r --arg tab "$tab" 'first(.result.panes[] | select(.tab_id == $tab) | .pane_id)')
    read -r target direction < <(herdr pane layout --pane "$some_pane" | jq -r '
      .result.layout.panes | max_by(.rect.width * .rect.height)
      | "\(.pane_id) \(if .rect.width > 2 * .rect.height then "right" else "down" end)"')
    pane=$(herdr pane split "$target" --direction "$direction" --no-focus | jq -r .result.pane.pane_id)
  fi
  echo "$pane" >"$state/$agent_id"
  herdr pane rename "$pane" "$(jq -r .agent_type <<<"$input")" >/dev/null
  herdr pane run "$pane" "clear; exec $(command -v herdr-subagent-view) $(printf %q "$transcript")" >/dev/null
  ;;
tool)
  # Only a pane still in the subagents tab moves, and only once.
  [ -f "$state/$agent_id" ] && [ ! -f "$state/$agent_id.moved" ] || exit 0
  pane=$(cat "$state/$agent_id")
  target=$(herdr workspace list | jq -r --argjson input "$input" '
    [$input.tool_input | .. | strings | scan("/[^\\s\"'"'"';|&()<>]+")] as $paths
    | first(.result.workspaces[]
        | select(.worktree.is_linked_worktree == true)
        | .worktree.checkout_path as $checkout
        | select(any($paths[]; . == $checkout or startswith($checkout + "/"))))
    | "\(.workspace_id) \(.active_tab_id)"')
  [ -n "$target" ] || exit 0
  read -r workspace tab <<<"$target"
  [ "$workspace" != "$(herdr pane get "$pane" | jq -r .result.pane.workspace_id)" ] || exit 0
  herdr pane move "$pane" --tab "$tab" --split right --no-focus |
    jq -r .result.move_result.pane.pane_id >"$state/$agent_id"
  touch "$state/$agent_id.moved"
  ;;
stop)
  pane=$(cat "$state/$agent_id" 2>/dev/null) || exit 0
  rm -f "$state/$agent_id" "$state/$agent_id.moved"
  herdr pane close "$pane" >/dev/null || true
  ;;
esac
