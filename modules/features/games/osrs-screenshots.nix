{
  # RuneLite keeps screenshots inside each client's home: the everyday client and, on a
  # Chronicle workstation, its dev clients and chronicle-agent slots. Copy them all into one
  # archive, <archive>/<character>/<category>/, adding files only (names carry a timestamp).
  flake.modules.homeManager.osrs-screenshots =
    { pkgs, ... }:
    let
      osrsScreenshots = pkgs.writeShellApplication {
        name = "osrs-screenshots";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.inotify-tools
          pkgs.rsync
        ];
        text = ''
          archive="''${OSRS_SCREENSHOTS_DIR:-$HOME/Pictures/OSRS}"

          sources() {
            local src
            for src in "$HOME/.runelite/screenshots" "$HOME"/.local/share/microbot-dev*/.runelite/screenshots \
              "''${MICROBOT_SLOTS_HOME:-$HOME/.local/share/microbot-slots}"/*/.runelite/screenshots; do
              if [[ -d "$src" ]]; then
                printf '%s\n' "$src"
              fi
            done
          }

          copy() {
            local src n
            mkdir -p "$archive"
            while IFS= read -r src; do
              n="$(rsync -a --ignore-existing --out-format='%n' "$src/" "$archive/" | grep -vc '/$' || true)"
              echo "$src: $n new"
            done < <(sources)
          }

          case "''${1:-}" in
            "") copy ;;
            --watch)
              copy
              while true; do
                mapfile -t dirs < <(sources)
                if ((''${#dirs[@]})); then
                  # Timeout so homes created later (a new slot) get watched too.
                  inotifywait -qq -r -t 600 -e close_write -e moved_to "''${dirs[@]}" || true
                else
                  sleep 600
                fi
                sleep 2
                copy
              done
              ;;
            *)
              echo "usage: osrs-screenshots [--watch]" >&2
              exit 2
              ;;
          esac
        '';
      };
    in
    {
      home.packages = [ osrsScreenshots ];

      systemd.user.services.osrs-screenshots = {
        Unit.Description = "Copy the OSRS clients' screenshots into ~/Pictures/OSRS";
        Service = {
          ExecStart = "${osrsScreenshots}/bin/osrs-screenshots --watch";
          Restart = "on-failure";
          RestartSec = 30;
        };
        Install.WantedBy = [ "default.target" ];
      };
    };
}
