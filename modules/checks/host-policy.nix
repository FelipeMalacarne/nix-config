{ self, ... }:
let
  saradomin = self.nixosConfigurations.saradomin.config;
  vm = self.nixosConfigurations.saradomin-vm.config;
  zaros = self.nixosConfigurations.zaros.config;
  zarosBtrfs = self.nixosConfigurations.zaros-btrfs.config;
  macbook = self.darwinConfigurations.macbook.config;
  homeOf = host: host.home-manager.users.${host.my.user.name};
in
{
  # Rules about concrete hosts. Feature behavior is checked on synthetic
  # fixtures beside each feature; values a host merely sets are not repeated.
  perSystem =
    {
      lib,
      mkAssertCheck,
      system,
      ...
    }:
    let
      selectedFeatures = import ./config/selected-features.nix { inherit lib; };
      # Games and GPU workloads run on zaros only, including the agent that
      # starts and drives the Microbot game client.
      workstationOnly = [
        "chronicle-agent"
        "gaming"
        "nvidia"
        "ollama"
        "recomplauncher"
        "sunshine"
      ];
      headless =
        host:
        !host.services.xserver.enable
        && !host.services.displayManager.sddm.enable
        && !host.services.greetd.enable;
      editor = host: (homeOf host).my.neovim.package.outPath;
      # Both system-disk layouts of zaros.
      zarosLayouts = [
        zaros
        zarosBtrfs
      ];
      # Disk swap must state its lower priority rather than leave it to the
      # kernel.
      swapsToZramFirst =
        host:
        host.zramSwap.enable
        && lib.all (swap: swap.priority != null && swap.priority < host.zramSwap.priority) host.swapDevices
        && host.boot.kernel.sysctl."vm.swappiness" > 100;
      # The filesystem that holds a path: its longest mount point prefix.
      fileSystemOf =
        host: path:
        let
          holds = mount: mount == "/" || path == mount || lib.hasPrefix "${mount}/" path;
          mounts = lib.filter holds (lib.attrNames host.fileSystems);
        in
        host.fileSystems.${lib.last (lib.sort (a: b: lib.stringLength a < lib.stringLength b) mounts)};
      buildsOffSystemDisk =
        host:
        let
          # Nix builds in /nix/var/nix/builds without the setting.
          buildDir = host.nix.settings.build-dir or "/nix/var/nix/builds";
          fileSystem = fileSystemOf host buildDir;
        in
        fileSystem.device != host.fileSystems."/".device
        && lib.elem buildDir (host.systemd.services.nix-daemon.unitConfig.WantsMountsFor or [ ]);
      # Every tmpfiles rule of a host as { type, path, age }.
      tmpfilesRules =
        host:
        lib.concatLists (
          lib.mapAttrsToList (
            _: paths:
            lib.concatLists (
              lib.mapAttrsToList (
                path: types:
                lib.mapAttrsToList (type: rule: {
                  inherit path type;
                  inherit (rule) age;
                }) types
              ) paths
            )
          ) host.systemd.tmpfiles.settings
        )
        ++ map (
          line:
          let
            fields = lib.filter (field: lib.isString field && field != "") (builtins.split "[[:space:]]+" line);
          in
          {
            type = lib.elemAt fields 0;
            path = lib.elemAt fields 1;
            age = if lib.length fields > 5 then lib.elemAt fields 5 else "-";
          }
        ) host.systemd.tmpfiles.rules;
      # The reinstall staging of docs/installer.md. No rule may create, write
      # or clean anything in it, and a rule on a directory above it may only
      # create that directory or change the directory alone.
      staging = "/mnt/games/migration";
      components = path: lib.filter (part: part != "") (lib.splitString "/" path);
      # Compares one path component the way a tmpfiles glob matches it.
      matches =
        pattern: name:
        builtins.match (lib.replaceStrings [ "\\*" "\\?" ] [ "[^/]*" "[^/]" ] (
          lib.escapeRegex pattern
        )) name != null;
      reachesStaging =
        rule:
        let
          ruleParts = components rule.path;
          stagingParts = components staging;
          shared = lib.min (lib.length ruleParts) (lib.length stagingParts);
          overlaps = lib.all (i: matches (lib.elemAt ruleParts i) (lib.elemAt stagingParts i)) (
            lib.range 0 (shared - 1)
          );
          inside = lib.length ruleParts >= lib.length stagingParts;
          # Modifiers such as ! and - change only when a rule runs.
          type = lib.replaceStrings [ "!" "-" "=" "~" "^" "$" ] [ "" "" "" "" "" "" ] rule.type;
          exclusion = lib.elem type [
            "x"
            "X"
          ];
          # Without + or an age, these leave an existing directory's contents alone.
          leavesContents =
            lib.elem type [
              "d"
              "v"
              "q"
              "Q"
              "a"
              "a+"
              "z"
              "h"
              "t"
              "L"
              "C"
            ]
            && lib.elem rule.age [
              "-"
              ""
            ];
        in
        overlaps && !exclusion && (inside || !leavesContents);
      stagingRules = lib.unique (
        lib.concatMap (host: lib.filter reachesStaging (tmpfilesRules host)) zarosLayouts
      );
    in
    {
      checks = {
        neovim-selection = mkAssertCheck "neovim-selection" [
          {
            assertion =
              editor saradomin == self.packages.x86_64-linux.neovim-minimal.outPath
              && editor vm == self.packages.x86_64-linux.neovim-minimal.outPath;
            message = "Servers must use the minimal editor.";
          }
          {
            assertion =
              editor zaros == self.packages.x86_64-linux.neovim-full.outPath
              && editor macbook == self.packages.aarch64-darwin.neovim-full.outPath;
            message = "Development workstations must use the full editor.";
          }
        ];

        agent-browser = mkAssertCheck "agent-browser" [
          {
            assertion = lib.all (host: !(homeOf host).programs.google-chrome.enable) [
              zaros
              macbook
            ];
            message = "Google Chrome must stay absent; Chromium is the agent browser.";
          }
        ];
      }
      // lib.optionalAttrs (system == "x86_64-linux") {
        server-policy = mkAssertCheck "server-policy" [
          {
            assertion = lib.all (host: lib.intersectLists workstationOnly (selectedFeatures host) == [ ]) [
              saradomin
              vm
            ];
            message = "Servers must not select gaming, GPU, game-streaming or game-client control features.";
          }
          {
            assertion = headless saradomin && headless vm;
            message = "Servers must stay headless.";
          }
        ];

        # Evaluation only: building the VM would build the layout's disk image.
        zaros-btrfs-vm = mkAssertCheck "zaros-btrfs-vm" [
          {
            assertion = lib.hasSuffix ".drv" zarosBtrfs.system.build.vmWithDisko.drvPath;
            message = "The zaros-btrfs layout must still evaluate as a vmWithDisko VM.";
          }
        ];

        zaros-disks = mkAssertCheck "zaros-disks" [
          {
            assertion = lib.all swapsToZramFirst zarosLayouts;
            message = "Zaros must swap to zram before its disk swap, which has an explicit lower priority, with swappiness above 100.";
          }
          {
            assertion = lib.all buildsOffSystemDisk zarosLayouts;
            message = "Zaros's nix-daemon must build on a disk other than the system disk and wait for its mount.";
          }
          {
            assertion = stagingRules == [ ];
            message = "No tmpfiles rule of zaros may create, write or clean anything in the reinstall staging ${staging}: ${
              lib.concatMapStringsSep ", " (rule: "${rule.type} ${rule.path}") stagingRules
            }.";
          }
        ];
      };
    };
}
