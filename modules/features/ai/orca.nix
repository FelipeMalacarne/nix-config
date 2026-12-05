{ inputs, self, ... }:
{
  flake.modules.homeManager.orca =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    {
      home.packages = [ inputs.orca.packages.${pkgs.stdenv.hostPlatform.system}.default ];

      # Orca sets ORCA_TERMINAL_HANDLE in its terminals and in the structured
      # sessions it starts for workers.
      programs.claude-code.rules = lib.mkIf config.programs.claude-code.enable {
        orca = ''
          # Orca

          When `ORCA_TERMINAL_HANDLE` is set, this session runs inside Orca.

          - Orca owns worktrees: get one through `orca orchestration worker-start`
            or `orca worktree create`, which run the repository's `orca.yaml`,
            never through `git worktree add` or Herdr.
          - Whoever opens a pull request owns it until it is ready to merge:
            follow its checks and fix what fails.
          - The worker that owns the pull request merges it, and only after a
            clean independent verification by another agent that did not write
            the code, using the repository's `verify` skill when it has one.
          - Before saying work is done, show real evidence: the command output,
            check result or artifact that proves it.
        '';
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
      alone = evalHome [ self.modules.homeManager.orca ];
      withClaude = evalHome [
        self.modules.homeManager.orca
        claudeClient
      ];
      rule = withClaude.programs.claude-code.rules.orca;
    in
    {
      checks.orca = mkAssertCheck "orca" [
        {
          assertion = !alone.programs.claude-code.enable && alone.programs.claude-code.rules == { };
          message = "Orca must not enable Claude Code or publish its rule to a disabled client.";
        }
        {
          assertion =
            lib.hasInfix "ORCA_TERMINAL_HANDLE" rule
            && lib.hasInfix "orca orchestration worker-start" rule
            && lib.hasInfix "git worktree add" rule;
          message = "The Orca rule must apply only inside Orca and keep worktrees in Orca.";
        }
      ];
    };
}
