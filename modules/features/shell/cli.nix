{
  flake.modules.homeManager.cli =
    { config, pkgs, ... }:
    {
      home.packages = with pkgs; [
        ripgrep
        fd
        jq
        bat
        dua
        fastfetch
        zip
        unzip
        p7zip-rar
        gnumake
        wakeonlan
        openssl
      ];

      programs.direnv = {
        enable = true;
        enableZshIntegration = true;
        nix-direnv.enable = true;
        # Worktrees criados pelo herdr (herdr worktree create) e pelo Orca nascem sem
        # `direnv allow`; são sempre de repositórios próprios, então o .envrc deles carrega direto.
        config.whitelist.prefix = [
          "${config.home.homeDirectory}/.herdr/worktrees"
          "${config.home.homeDirectory}/orca/workspaces"
        ];
      };

      programs.tmux.enable = true;

      programs.fzf = {
        enable = true;
        enableZshIntegration = true;
      };

      programs.eza = {
        enable = true;
        enableZshIntegration = true;
      };

      programs.zoxide = {
        enable = true;
        enableZshIntegration = true;
      };
    };
}
