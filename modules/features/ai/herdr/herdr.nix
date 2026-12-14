{ config, ... }:
let
  registry = config.flake.modules.homeManager;
in
{
  flake.modules.homeManager.herdr =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      herdr = config.programs.herdr.package;
      claude = config.programs.claude-code;
      skill = "${herdr}/share/skills/herdr/herdr";
      # Herdr's bundled Claude integration with python3 pinned: upstream skips
      # session reporting silently when python3 is missing from PATH.
      claudeHook = pkgs.runCommand "herdr-claude-hook" { } ''
        substitute ${herdr}/share/herdr/integrations/claude/herdr-agent-state.sh $out \
          --replace-fail python3 ${pkgs.python3}/bin/python3
      '';
      rules = worktreeRule: ''
        # Herdr

        When `HERDR_ENV` is `1` and `ORCA_TERMINAL_HANDLE` is not set, this
        session runs inside a Herdr pane and this rule applies. Inside Orca,
        the Orca rule replaces it.

        ${worktreeRule}
        - Run processes that must outlive the turn, such as dev servers and
          watchers, in a sibling pane: `herdr pane split --current --no-focus`,
          then `herdr pane run`.
        - Read the `herdr` skill before any other Herdr command.
      '';
      opencodeRule = ''
        - Create git worktrees with
          `herdr worktree create --cwd <repo> --branch <branch> --no-focus`,
          never with `git worktree add`. Herdr places them under
          `~/.herdr/worktrees/` and opens a workspace for each.
        - Remove each worktree you created with
          `herdr worktree remove --workspace <id>` as soon as its branch is
          pushed or abandoned and `git status` shows nothing to keep. A later
          fix to the same branch creates a new worktree. Before ending a task,
          run `herdr worktree list --cwd <repo>` and remove yours; ask before
          removing one you did not create.'';
      # EnterWorktree asks before entering a path outside the repository, so
      # Claude Code places Claude's worktrees instead of Herdr.
      claudeRule = ''
        - Work in a git worktree yourself only through `EnterWorktree` with a
          `name`, never through `git worktree add`. Claude Code places it under
          `<repo>/.claude/worktrees/`, and a hook moves this pane into a Herdr
          workspace for it.
        - As soon as the branch is pushed or abandoned and `git status` shows
          nothing to keep, leave with `ExitWorktree` (`action: "remove"`),
          which moves the pane back and deletes the worktree; leave with
          `action: "keep"` while work remains. Ask before removing a worktree
          you did not create.
        - Hand delegated or parallel work to subagents, with
          `isolation: "worktree"` when they change files. Claude Code deletes
          such a worktree only when the subagent left it unchanged; once its
          branch is pushed or abandoned and `git status` there shows nothing
          to keep, remove it with `git worktree remove <path>`.
        - Start a separate agent session only when the user asks for one:
          `herdr worktree create --cwd <repo> --branch <branch> --no-focus`,
          then `herdr agent start <name> --kind claude --pane <root_pane> -- "<task>"`
          with the `root_pane` it returns. Herdr runs no setup script, so put
          the repository's worktree setup, if it has one, in the task. Follow
          the agent with `herdr agent wait` and `herdr agent read`, and remove
          the worktree with `herdr worktree remove --workspace <id>`, which
          also closes the agent, once its branch is pushed or abandoned.'';
      # Claude's WorktreeCreate hook skips worktrees made through Bash, so the
      # rule is enforced on the Bash call instead. Inside Orca the Orca rule
      # forbids EnterWorktree, so the reason points to an Orca worker.
      worktreeGuard = pkgs.writeShellScript "herdr-worktree-guard" ''
        [ "''${HERDR_ENV:-}" = 1 ] || exit 0
        ${lib.getExe pkgs.jq} -r '.tool_input.command // ""' |
          ${lib.getExe pkgs.gnugrep} -Eq '\bgit\b.*\bworktree[[:space:]]+add\b' || exit 0
        if [ -n "''${ORCA_TERMINAL_HANDLE:-}" ]; then
          reason='Inside Orca, get a worktree from an Orca worker (`orca orchestration worker-start`) instead of `git worktree add`.'
        else
          reason='Inside Herdr, work in worktrees through the EnterWorktree tool instead of `git worktree add`.'
        fi
        ${lib.getExe pkgs.jq} -n --arg reason "$reason" '{
          hookSpecificOutput: {
            hookEventName: "PreToolUse",
            permissionDecision: "deny",
            permissionDecisionReason: $reason
          }
        }'
      '';
      followWorktree = pkgs.writeShellApplication {
        name = "herdr-follow-worktree";
        runtimeInputs = [
          herdr
          pkgs.git
          pkgs.jq
        ];
        text = builtins.readFile ./config/follow-worktree.sh;
      };
      subagentView = pkgs.writeShellApplication {
        name = "herdr-subagent-view";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.jq
        ];
        text = ''
          tail -n +1 -F "$1" 2>/dev/null | jq --unbuffered -rj -f ${./config/subagent-view.jq}
        '';
      };
      subagentPane = pkgs.writeShellApplication {
        name = "herdr-subagent-pane";
        runtimeInputs = [
          herdr
          pkgs.jq
          subagentView
        ];
        text = builtins.readFile ./config/subagent-pane.sh;
      };
      json = pkgs.formats.json { };
      command = exe: [
        {
          hooks = [
            {
              type = "command";
              command = exe;
              timeout = 30;
            }
          ];
        }
      ];
      # A plugin's hooks add to settings.json's. The writable settings keep a
      # locally changed hook array whole, so a new settings hook is lost once
      # another tool, such as Orca, has added hooks for the same event.
      # EnterWorktree and ExitWorktree change the session's directory without
      # firing CwdChanged.
      hooksPlugin = pkgs.runCommand "claude-herdr-hooks" { } ''
        install -Dm644 ${json.generate "plugin.json" { name = "herdr-hooks"; }} \
          $out/.claude-plugin/plugin.json
        install -Dm644 ${
          json.generate "hooks.json" {
            hooks = {
              PostToolUse =
                map (group: group // { matcher = "^(EnterWorktree|ExitWorktree)$"; }) (
                  command (lib.getExe followWorktree)
                )
                ++ command "${lib.getExe subagentPane} tool";
              SubagentStart = command "${lib.getExe subagentPane} start";
              SubagentStop = command "${lib.getExe subagentPane} stop";
            };
          }
        } $out/hooks/hooks.json
      '';
    in
    {
      programs.herdr = {
        enable = true;
        # Onboarding and the settings panel write config.toml; activation merges
        # the declared values back over it.
        mutableSettings = true;
        settings = {
          onboarding = false;
          # Follow the Stylix-themed terminal palette.
          theme.name = "terminal";
          # Nix pins the binary, so upstream update notices cannot be acted on.
          update.version_check = false;
          # Desktop notifications through the outer terminal, also over SSH.
          ui.toast.delivery = "terminal";
          # Keys for actions Herdr leaves unset, avoiding the us(intl) dead keys
          # (' " ` ~ ^). A declared key that matches another action's default
          # disables that default silently; checks.herdr-integration rejects it.
          keys = {
            last_pane = "prefix+;";
            next_agent = "prefix+a";
            previous_agent = "prefix+shift+a";
            # Hyprland moves between workspaces with SUPER+[ and SUPER+].
            previous_workspace = "prefix+{";
            next_workspace = "prefix+}";
            move_tab_previous = "prefix+<";
            move_tab_next = "prefix+>";
            open_worktree = "prefix+shift+o";
            clear_pane = "prefix+shift+c";
            # Direct chords repeat while held; prefix+r stays as resize mode.
            resize_pane_left = "ctrl+alt+shift+left";
            resize_pane_down = "ctrl+alt+shift+down";
            resize_pane_up = "ctrl+alt+shift+up";
            resize_pane_right = "ctrl+alt+shift+right";
            # Matches the Neovim <leader>| split.
            split_vertical = [
              "prefix+v"
              "prefix+|"
            ];
            command = [
              {
                key = "prefix+t";
                type = "popup";
                command = "exec \"\${SHELL:-sh}\"";
                description = "scratch shell";
                width = "80%";
                height = "80%";
              }
              {
                key = "prefix+ctrl+g";
                type = "popup";
                command = "lazygit";
                description = "lazygit";
                width = "90%";
                height = "90%";
              }
            ];
          };
        };
      };

      programs.opencode = lib.mkIf config.programs.opencode.enable {
        skills.herdr = skill;
        context = rules opencodeRule;
      };

      # Mirrors `herdr integration install claude`: the same hook path and entry
      # keep `herdr integration status` current and a reinstall from duplicating it.
      programs.claude-code = lib.mkIf claude.enable {
        skills.herdr = skill;
        rules.herdr = rules claudeRule;
        hooks."herdr-agent-state.sh" = claudeHook;
        hooks."herdr-worktree-guard.sh" = worktreeGuard;
        plugins.herdr-hooks = hooksPlugin;
        settings.hooks.PreToolUse = [
          {
            matcher = "Bash";
            hooks = [
              {
                type = "command";
                command = "bash '${claude.configDir}/hooks/herdr-worktree-guard.sh'";
                timeout = 10;
              }
            ];
          }
        ];
        settings.hooks.SessionStart = [
          {
            matcher = "^(startup|resume|clear|compact|fork)$";
            hooks = [
              {
                type = "command";
                command = "bash '${claude.configDir}/hooks/herdr-agent-state.sh' session";
                timeout = 10;
              }
            ];
          }
        ];
      };
    };

  perSystem =
    {
      lib,
      pkgs,
      evalHome,
      mkAssertCheck,
      ...
    }:
    let
      claudeClient.programs.claude-code = {
        enable = true;
        package = pkgs.writeShellScriptBin "claude" "exit 0";
      };
      opencodeClient.programs.opencode = {
        enable = true;
        package = pkgs.writeShellScriptBin "opencode" "exit 0";
      };
      absent = evalHome [ ];
      alone = evalHome [ registry.herdr ];
      withClaude = evalHome [
        registry.herdr
        claudeClient
      ];
      withOpencode = evalHome [
        registry.herdr
        opencodeClient
      ];
      hooksDir = "${withClaude.programs.claude-code.configDir}/hooks";
      hookPath = "${hooksDir}/herdr-agent-state.sh";
      # Answers the worktree hook's queries as a Herdr server would after it
      # opened a workspace for the worktree, and logs every command.
      fakeHerdr = pkgs.writeShellScriptBin "herdr" ''
        echo "$*" >> "$HERDR_LOG"
        case "$1 $2" in
          "pane current") echo '{"result":{"pane":{"pane_id":"w1:p1","workspace_id":"w1","focused":true}}}' ;;
          "workspace list") printf '{"result":{"workspaces":[{"workspace_id":"w2","worktree":{"checkout_path":"%s"}}]}}' "$HERDR_CHECKOUT" ;;
          "pane list") echo '{"result":{"panes":[{"pane_id":"w2:p1","agent":null}]}}' ;;
          "pane process-info") echo '{"result":{"process_info":{"foreground_process_group_id":7,"shell_pid":7}}}' ;;
        esac
      '';
      followWithFakeHerdr = pkgs.writeShellApplication {
        name = "herdr-follow-worktree";
        runtimeInputs = [
          fakeHerdr
          pkgs.git
          pkgs.jq
        ];
        text = builtins.readFile ./config/follow-worktree.sh;
      };
      settings = (pkgs.formats.toml { }).generate "herdr-config.toml" alone.programs.herdr.settings;
      jq = lib.getExe pkgs.jq;
      declaredKeys = pkgs.writeText "herdr-keys.json" (
        builtins.toJSON alone.programs.herdr.settings.keys
      );
      keyReference = "${alone.programs.herdr.package.src}/docs/next/website/src/data/config-reference.json";
      # Herdr registers declared keys before its defaults and skips a default
      # whose key is taken without a diagnostic, so `herdr config check` passes.
      shadowedDefaults = pkgs.writeText "herdr-shadowed-defaults.jq" ''
        def list: if type == "array" then . else [.] end;
        def norm: split("+") | (.[-1] |= if test("^[A-Z]$") then "shift+" + ascii_downcase else . end) | join("+");
        $declared[0] as $keys
        | ($keys | del(.command, .prefix)) as $fields
        | [
            ($fields | to_entries[] | {field: .key, key: (.value | list[] | norm)}),
            (($keys.command // [])[] | {field: "command \(.key)", key: (.key | norm)})
          ] as $taken
        | $reference[0].sections[] | select(.id == "keys") | .keys[]
        | select(.default != "unset" and .key != "keys.prefix")
        | (.key | ltrimstr("keys.")) as $field
        | select($fields | has($field) | not)
        | (.default | fromjson | list[] | norm) as $key
        | $taken[] | select(.key == $key)
        | "\(.field) takes \($key) and silently disables the default \($field)"
      '';
      shadowed =
        declared:
        "${jq} -rn --slurpfile declared ${declared} --slurpfile reference ${keyReference} -f ${shadowedDefaults}";
    in
    {
      checks.herdr = mkAssertCheck "herdr" [
        {
          assertion = !absent.programs.herdr.enable;
          message = "Herdr must stay disabled unless the aspect is imported.";
        }
        {
          assertion = alone.programs.herdr.enable && !alone.programs.claude-code.enable;
          message = "Importing herdr must enable Herdr without enabling Claude Code.";
        }
        {
          assertion = alone.programs.claude-code.skills == { } && alone.programs.opencode.skills == { };
          message = "Herdr must not publish skills to clients that are not enabled.";
        }
        {
          assertion = withClaude.programs.claude-code.skills ? herdr;
          message = "Herdr must publish its skill to an enabled Claude Code.";
        }
        {
          assertion = alone.programs.claude-code.rules == { } && alone.programs.opencode.context == "";
          message = "Herdr must not publish its rule to clients that are not enabled.";
        }
        {
          assertion =
            lib.hasInfix "EnterWorktree" withClaude.programs.claude-code.rules.herdr
            && lib.hasInfix ''isolation: "worktree"'' withClaude.programs.claude-code.rules.herdr
            && lib.hasInfix "herdr agent start" withClaude.programs.claude-code.rules.herdr
            && lib.hasInfix "herdr worktree create" withOpencode.programs.opencode.context;
          message = "Herdr must have Claude Code enter worktrees through EnterWorktree, delegate to worktree-isolated subagents and start Herdr agents on request, and OpenCode create worktrees through Herdr.";
        }
        {
          assertion =
            withClaude.programs.claude-code.plugins ? herdr-hooks
            && !(withClaude.programs.claude-code.settings.hooks ? PostToolUse);
          message = "Herdr must move the Claude pane through a plugin hook, not a settings.json hook.";
        }
        {
          assertion =
            withClaude.programs.claude-code.settings.hooks.PreToolUse == [
              {
                matcher = "Bash";
                hooks = [
                  {
                    type = "command";
                    command = "bash '${hooksDir}/herdr-worktree-guard.sh'";
                    timeout = 10;
                  }
                ];
              }
            ];
          message = "The Claude PreToolUse hook must call the managed worktree guard for Bash.";
        }
        {
          assertion =
            (lib.head withClaude.programs.claude-code.settings.hooks.SessionStart).hooks == [
              {
                type = "command";
                command = "bash '${hookPath}' session";
                timeout = 10;
              }
            ];
          message = "The Claude SessionStart hook must call the managed Herdr hook.";
        }
      ];

      # Herdr's own parsers accept the generated config and the managed hook,
      # the installed guard denies only `git worktree add` inside Herdr, and
      # the worktree hook leaves panes outside Herdr and subagents alone and
      # moves the session's pane into the worktree's workspace as its own tab.
      checks.herdr-integration = pkgs.runCommand "herdr-integration" { } ''
        export HOME=$TMPDIR/home
        mkdir -p $HOME
        HERDR_CONFIG_PATH=${settings} ${lib.getExe alone.programs.herdr.package} config check
        ${shadowed declaredKeys} > shadowed
        if [ -s shadowed ]; then cat shadowed >&2; exit 1; fi
        echo '{"last_pane": "prefix+c"}' > taken.json
        ${shadowed "taken.json"} | grep 'disables the default new_tab'
        cp -rL ${withClaude.home-files}/.claude $HOME/.claude
        ${lib.getExe alone.programs.herdr.package} integration status | grep '^claude: current '

        guard() {
          printf '{"tool_input":{"command":"%s"}}' "$2" |
            HERDR_ENV=$1 ORCA_TERMINAL_HANDLE=''${3:-} bash $HOME/.claude/hooks/herdr-worktree-guard.sh
        }
        guard 1 'git worktree add ../x -b x' |
          ${lib.getExe pkgs.jq} -e '.hookSpecificOutput | .permissionDecision == "deny"
            and (.permissionDecisionReason | contains("EnterWorktree"))'
        # Inside Orca the guard still denies, but points to an Orca worker.
        guard 1 'git worktree add ../x -b x' term_x |
          ${lib.getExe pkgs.jq} -e '.hookSpecificOutput | .permissionDecision == "deny"
            and (.permissionDecisionReason | contains("orca orchestration worker-start"))
            and (.permissionDecisionReason | contains("EnterWorktree") | not)'
        [ -z "$(guard "" 'git worktree add ../x -b x' term_x)" ]
        guard 1 'git -C /repo worktree add /tmp/x' |
          ${lib.getExe pkgs.jq} -e '.hookSpecificOutput.permissionDecision == "deny"'
        [ -z "$(guard 1 'git worktree list')" ]
        [ -z "$(guard 1 'herdr worktree create --branch x --no-focus')" ]
        [ -z "$(guard "" 'git worktree add ../x -b x')" ]

        # Outside Herdr and for subagents the pane stays where it is.
        plugin=${withClaude.programs.claude-code.plugins.herdr-hooks}
        ${lib.getExe pkgs.jq} -e '.name == "herdr-hooks"' $plugin/.claude-plugin/plugin.json
        follow=$(${lib.getExe pkgs.jq} -er \
          '.hooks.PostToolUse[] | select(.matcher == "^(EnterWorktree|ExitWorktree)$") | .hooks[0].command' \
          $plugin/hooks/hooks.json)
        follow() { HERDR_ENV=$1 $follow <<<"$2"; }
        follow "" '{"cwd":"/nonexistent"}'
        follow 1 '{"cwd":"/nonexistent","agent_id":"a"}'

        # Inside Herdr the pane moves into the worktree's workspace as its own
        # tab, and the idle shell Herdr opened there closes.
        ${lib.getExe pkgs.git} init -q repo
        checkout=$(cd repo && pwd -P)
        HERDR_ENV=1 HERDR_LOG=$PWD/herdr.log HERDR_CHECKOUT=$checkout \
          ${lib.getExe followWithFakeHerdr} <<<"{\"cwd\":\"$checkout\"}"
        grep -qx 'pane move w1:p1 --new-tab --workspace w2 --focus' herdr.log
        grep -qx 'pane close w2:p1' herdr.log

        # Subagent panes stay closed outside Herdr, and the viewer renders the
        # prompt, tool calls and results of a subagent transcript.
        ${lib.getExe pkgs.jq} -r '.hooks[][].hooks[].command | select(contains("subagent-pane"))' \
          $plugin/hooks/hooks.json > subagent-hooks
        [ "$(wc -l < subagent-hooks)" = 3 ]
        while read -r hook; do
          HERDR_ENV= $hook <<<'{"agent_id":"a"}'
        done < subagent-hooks
        cat > transcript.jsonl <<'EOF'
        {"type":"user","message":{"content":"run pwd"}}
        {"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash","input":{"command":"pwd"}}]}}
        {"type":"user","message":{"content":[{"type":"tool_result","content":"/repo"}]}}
        {"type":"assistant","message":{"content":[{"type":"text","text":"It is /repo."}]}}
        EOF
        ${lib.getExe pkgs.jq} -rj -f ${./config/subagent-view.jq} transcript.jsonl | sed 's/\x1b\[[0-9;]*m//g' > view
        grep -qx '▶ run pwd' view
        grep -qx '● Bash pwd' view
        grep -qx '  ⎿ /repo' view
        grep -qx 'It is /repo.' view
        touch $out
      '';
    };
}
