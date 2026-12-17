{ config, ... }:
let
  registry = config.flake.modules;
  # PipeWire sink that Discord's output device points at. Its monitor is the
  # Discord track; the loopback plays it on the default output.
  discordSink = "discord";
  discordLoopback = "discord-loopback";
in
{
  flake.modules.nixos.recording =
    { pkgs, ... }:
    {
      environment.systemPackages = [ pkgs.kdePackages.kdenlive ];

      programs.obs-studio = {
        enable = true;
        package = pkgs.obs-studio.override {
          cudaSupport = true;
        };
        plugins = [ pkgs.obs-studio-plugins.obs-pipewire-audio-capture ];
      };

      services.pipewire.extraConfig.pipewire."90-discord-sink"."context.modules" = [
        {
          name = "libpipewire-module-loopback";
          args = {
            "node.description" = "Discord";
            "capture.props" = {
              "node.name" = discordSink;
              "media.class" = "Audio/Sink";
              "audio.position" = [
                "FL"
                "FR"
              ];
              # Never chosen as the default output.
              "priority.session" = 0;
              "priority.driver" = 0;
            };
            "playback.props" = {
              "node.name" = discordLoopback;
              "node.passive" = true;
            };
          };
        }
      ];

      home-manager.sharedModules = [ registry.homeManager.recording ];
    };

  flake.modules.homeManager.recording =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.recording;
      obsDir = "${config.xdg.configHome}/obs-studio";
      trackMask =
        tracks: lib.foldl' builtins.bitOr 0 (map (track: lib.elemAt [ 1 2 4 8 16 32 ] (track - 1)) tracks);
      microphone = name: tracks: {
        inherit name;
        id = "pulse_input_capture";
        settings.device_id = cfg.microphone;
        mixers = trackMask tracks;
      };
      # Track 1 mixes every stem; tracks 2-5 hold one source each.
      spec = {
        profile = "Untitled";
        collection = "Untitled";
        basic = {
          Output.Mode = "Advanced";
          # P010 renders through a 16-bit float canvas that, with OpenGL on
          # OBS 32.2, applies the sRGB curve twice and washes out the
          # recording. Stay on 8-bit.
          Video.ColorFormat = "NV12";
          AdvOut = {
            RecType = "Standard";
            RecFilePath = "${config.home.homeDirectory}/Videos/OBS";
            RecFormat2 = "hybrid_mp4";
            RecEncoder = "obs_nvenc_hevc_tex";
            RecAudioEncoder = "libfdk_aac";
            RecUseRescale = false;
            RecTracks = trackMask [
              1
              2
              3
              4
              5
            ];
          }
          // lib.genAttrs (map (track: "Track${toString track}Bitrate") (lib.range 1 5)) (_: 192);
        };
        recordEncoder = {
          rate_control = "CQP";
          cqp = 18;
          preset = "p7";
          keyint_sec = 2;
          profile = "main";
        };
        channels = {
          AuxAudioDevice1 = microphone "Mic/Aux" [
            1
            2
          ];
          AuxAudioDevice2 = microphone "Mic (cru)" [ 5 ];
          DesktopAudioDevice1 = {
            name = "Discord";
            id = "pulse_output_capture";
            settings.device_id = "${discordSink}.monitor";
            mixers = trackMask [
              1
              3
            ];
          };
        };
        scene = "Scene";
        sceneSources = [
          {
            name = "Jogo";
            id = "pipewire_audio_application_capture";
            settings = {
              CaptureMode = 1;
              ExceptApp = true;
              # Everything but Chromium (Discord and the other web apps),
              # Firefox, the Discord loopback and OBS's own monitoring output.
              apps = map (value: { inherit value; }) [
                "chromium"
                "firefox"
                discordLoopback
                "obs"
              ];
            };
            mixers = trackMask [
              1
              4
            ];
          }
        ];
        websocket = {
          server_enabled = true;
          auth_required = true;
        };
      };
      specFile = pkgs.writeText "obs-spec.json" (builtins.toJSON spec);
      obsConfig = pkgs.writeShellApplication {
        name = "obs-config";
        text = ''
          exec ${lib.getExe pkgs.python3} -B ${./config/obs_config.py} ${specFile} ${lib.escapeShellArg obsDir} "$@"
        '';
      };
      obsCheck = pkgs.writeShellApplication {
        name = "obs-check";
        runtimeInputs = [
          obsConfig
          pkgs.jq
          pkgs.pipewire
        ];
        text = ''
          status=0
          obs-config check || status=1
          graph=$(pw-dump)
          if ! jq -e '.[] | select(.info.props["node.name"]? == "${discordSink}")' <<< "$graph" > /dev/null; then
            echo "drift: PipeWire sink ${discordSink} is missing" >&2
            status=1
          elif ! jq -e --arg sink ${discordSink} -f ${./config/discord-routed.jq} <<< "$graph" > /dev/null; then
            echo "warning: Chromium is playing, but nothing reaches the ${discordSink} sink." >&2
            echo "         In Discord, set Voice & Video > Output Device to Discord." >&2
          fi
          if [ "$status" -eq 0 ]; then
            echo "OBS is ready to record."
          fi
          exit "$status"
        '';
      };
      obsChapter = pkgs.writeShellApplication {
        name = "obs-chapter";
        runtimeInputs = [
          pkgs.jq
          pkgs.obs-cmd
        ];
        # The password stays in obs-websocket's own file; the environment keeps
        # it out of the process list.
        text = ''
          websocket=${lib.escapeShellArg "${obsDir}/plugin_config/obs-websocket/config.json"}
          OBS_WEBSOCKET_URL=$(jq -r '"obsws://localhost:\(.server_port)/\(.server_password)"' "$websocket")
          export OBS_WEBSOCKET_URL
          exec obs-cmd recording create-chapter
        '';
      };
    in
    {
      options.my.recording.microphone = lib.mkOption {
        type = lib.types.str;
        example = "alsa_input.usb-Vendor_Microphone-00.analog-stereo";
        description = "PulseAudio source name of the microphone OBS records.";
      };
      options.my.recording.specFile = lib.mkOption {
        type = lib.types.package;
        internal = true;
        readOnly = true;
        description = "Generated settings that obs-config enforces.";
      };

      config = {
        my.recording.specFile = specFile;

        home.packages = [
          obsConfig
          obsCheck
          obsChapter
        ];

        xdg.desktopEntries.obs-chapter = {
          name = "OBS chapter marker";
          exec = lib.getExe obsChapter;
          terminal = false;
          noDisplay = true;
        };

        home.activation.obsConfig = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
          run ${lib.getExe obsConfig} apply
        '';
      };
    };
}
