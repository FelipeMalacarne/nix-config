# Moves this Claude Code pane into the Herdr workspace of the checkout the
# session works in. Runs after EnterWorktree and ExitWorktree.
[ "${HERDR_ENV:-}" = 1 ] || exit 0
input=$(cat)
# A subagent's worktree belongs to the subagent, not to the pane.
jq -e 'has("agent_id")' <<<"$input" >/dev/null && exit 0
checkout=$(git -C "$(jq -r .cwd <<<"$input")" rev-parse --show-toplevel)
git_dir=$(git -C "$checkout" rev-parse --absolute-git-dir)
common_dir=$(git -C "$checkout" rev-parse --path-format=absolute --git-common-dir)

pane=$(herdr pane current --current | jq .result.pane)
pane_id=$(jq -r .pane_id <<<"$pane")
focus=$(jq -r 'if .focused then "--focus" else "--no-focus" end' <<<"$pane")

workspace=$(herdr workspace list | jq --arg checkout "$checkout" \
  'first(.result.workspaces[] | select(.worktree.checkout_path == $checkout)) // empty')
if [ -z "$workspace" ]; then
  if [ "$git_dir" = "$common_dir" ]; then
    # The main checkout's workspace closed when this pane, its last, left it.
    workspace=$(herdr workspace create --cwd "$checkout" --no-focus | jq .result.workspace)
  else
    # Herdr opens worktrees only from the main checkout.
    workspace=$(herdr worktree open --cwd "$(dirname "$common_dir")" --path "$checkout" --no-focus |
      jq .result.workspace)
  fi
fi
workspace_id=$(jq -r .workspace_id <<<"$workspace")
[ "$workspace_id" != "$(jq -r .workspace_id <<<"$pane")" ] || exit 0

# A workspace Herdr opens for a worktree holds one idle shell; the session
# replaces it.
placeholder=$(herdr pane list --workspace "$workspace_id" |
  jq -r '.result.panes | if length == 1 and .[0].agent == null then .[0].pane_id else empty end')
if [ -n "$placeholder" ] && ! herdr pane process-info --pane "$placeholder" |
  jq -e '.result.process_info | .foreground_process_group_id == .shell_pid' >/dev/null; then
  placeholder=
fi

# The pane arrives as its own tab: splitting into the active tab would pair it
# with an unrelated pane, and the tab it left closed if it was its last pane.
herdr pane move "$pane_id" --new-tab --workspace "$workspace_id" "$focus" >/dev/null
[ -z "$placeholder" ] || herdr pane close "$placeholder" >/dev/null
