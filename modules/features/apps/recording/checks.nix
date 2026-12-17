{ config, ... }:
let
  registry = config.flake.modules;
in
{
  perSystem =
    {
      lib,
      pkgs,
      fixtures,
      evalHome,
      mkAssertCheck,
      ...
    }:
    let
      microphone = "alsa_input.usb-Fixture_Microphone-00.analog-stereo";
      absent = fixtures.desktopProfile;
      selected = fixtures.mkFeatureConfig [
        registry.nixos.base
        registry.nixos.desktop
        registry.nixos.recording
        (
          { config, ... }:
          {
            home-manager.users.${config.my.user.name}.my.recording = { inherit microphone; };
          }
        )
      ];
      home = fixtures.homeOf selected;
      standalone = evalHome [
        registry.homeManager.recording
        { my.recording = { inherit microphone; }; }
      ];
      sinkModules = selected.services.pipewire.extraConfig.pipewire."90-discord-sink"."context.modules";
      spec = builtins.fromJSON (builtins.readFile home.my.recording.specFile);
    in
    {
      checks.recording = mkAssertCheck "recording" [
        {
          assertion =
            !absent.programs.obs-studio.enable
            && !(absent.services.pipewire.extraConfig.pipewire ? "90-discord-sink");
          message = "OBS and the Discord sink must stay off without the recording aspect.";
        }
        {
          assertion =
            selected.programs.obs-studio.enable
            && lib.any (
              plugin: lib.hasPrefix "obs-pipewire-audio-capture" plugin.name
            ) selected.programs.obs-studio.plugins;
          message = "recording must install OBS with PipeWire application audio capture.";
        }
        {
          assertion =
            lib.length sinkModules == 1
            && (lib.head sinkModules).args."capture.props"."node.name" == "discord"
            && (lib.head sinkModules).args."capture.props"."priority.session" == 0;
          message = "recording must declare the Discord sink without making it the default output.";
        }
        {
          assertion =
            spec.channels.AuxAudioDevice1.settings.device_id == microphone
            && spec.channels.AuxAudioDevice2.settings.device_id == microphone;
          message = "Both microphone captures must record the host's microphone.";
        }
        {
          assertion = lib.hasInfix "obs-config apply" home.home.activation.obsConfig.data;
          message = "Activation must merge the OBS settings.";
        }
        {
          assertion = standalone.xdg.desktopEntries ? obs-chapter && standalone.home.activation ? obsConfig;
          message = "The Home Manager half must work without the NixOS half.";
        }
      ];

      checks.recording-obs-config =
        pkgs.runCommand "recording-obs-config"
          {
            OBS_SPEC = home.my.recording.specFile;
            nativeBuildInputs = [ pkgs.jq ];
          }
          ''
            ${pkgs.python3}/bin/python3 -B ${./config}/test_obs_config.py

            # A Chromium stream counts as routed only while a link feeds the sink.
            routed() { jq -e --arg sink discord -f ${./config/discord-routed.jq} > /dev/null; }
            sink='{"id": 1, "info": {"props": {"node.name": "discord"}}}'
            chromium='{"id": 2, "info": {"props": {"media.class": "Stream/Output/Audio", "application.process.binary": "chromium"}}}'
            link='{"type": "PipeWire:Interface:Link", "info": {"input-node-id": 1}}'
            routed <<< "[$sink]"
            routed <<< "[$sink, $chromium, $link]"
            if routed <<< "[$sink, $chromium]"; then exit 1; fi
            touch "$out"
          '';
    };
}
