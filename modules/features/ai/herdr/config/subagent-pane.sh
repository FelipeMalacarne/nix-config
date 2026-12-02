# Gives a subagent that works in a Herdr worktree a pane in that worktree's
# workspace, which mirrors what it does. SubagentStart records the subagent,
# its first tool call on a path inside a worktree other than the parent's
# opens the pane, and SubagentStop closes it. Subagents never get a pane in
# the parent's workspace.
[ "${HERDR_ENV:-}" = 1 ] || exit 0
input=$(cat)
agent_id=$(jq -r '.agent_id // empty' <<<"$input")
[ -n "$agent_id" ] || exit 0
state=${XDG_RUNTIME_DIR:-/tmp}/herdr-subagents/$agent_id
mkdir -p "$(dirname "$state")"

case "$1" in
start)
  parent=$(jq -r .transcript_path <<<"$input")
  jq -n --arg transcript "${parent%.jsonl}/subagents/agent-$agent_id.jsonl" \
    --arg type "$(jq -r .agent_type <<<"$input")" \
    --arg workspace "$(herdr pane current --current | jq -r .result.pane.workspace_id)" \
    '{$transcript, $type, $workspace}' >"$state"
  ;;
tool)
  [ -f "$state" ] && [ "$(jq -r '.pane // empty' "$state")" = "" ] || exit 0
  workspace=$(herdr workspace list | jq -r --argjson input "$input" --slurpfile state "$state" '
    [$input.tool_input | .. | strings | scan("/[^\\s\"'"'"';|&()<>]+")] as $paths
    | first(.result.workspaces[]
        | select(.worktree.is_linked_worktree == true and .workspace_id != $state[0].workspace)
        | .worktree.checkout_path as $checkout
        | select(any($paths[]; . == $checkout or startswith($checkout + "/"))))
    | .workspace_id')
  [ -n "$workspace" ] || exit 0
  # Split the largest pane of the active tab along its longer side, so
  # several subagents in one worktree tile. A cell is about twice as tall as
  # it is wide.
  tab=$(herdr workspace get "$workspace" | jq -r .result.workspace.active_tab_id)
  some_pane=$(herdr pane list --workspace "$workspace" |
    jq -r --arg tab "$tab" 'first(.result.panes[] | select(.tab_id == $tab) | .pane_id)')
  read -r target direction < <(herdr pane layout --pane "$some_pane" | jq -r '
    .result.layout.panes | max_by(.rect.width * .rect.height)
    | "\(.pane_id) \(if .rect.width > 2 * .rect.height then "right" else "down" end)"')
  pane=$(herdr pane split "$target" --direction "$direction" --no-focus | jq -r .result.pane.pane_id)
  jq --arg pane "$pane" '.pane = $pane' "$state" >"$state.new" && mv "$state.new" "$state"
  herdr pane rename "$pane" "$(jq -r .type "$state")" >/dev/null
  herdr pane run "$pane" \
    "clear; exec $(command -v herdr-subagent-view) $(printf %q "$(jq -r .transcript "$state")")" >/dev/null
  ;;
stop)
  [ -f "$state" ] || exit 0
  pane=$(jq -r '.pane // empty' "$state")
  rm -f "$state"
  [ -z "$pane" ] || herdr pane close "$pane" >/dev/null || true
  ;;
esac
