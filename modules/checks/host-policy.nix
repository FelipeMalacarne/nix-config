{ self, ... }:
let
  saradomin = self.nixosConfigurations.saradomin.config;
  vm = self.nixosConfigurations.saradomin-vm.config;
  zaros = self.nixosConfigurations.zaros.config;
  zarosDataBtrfs = self.nixosConfigurations.zaros-data-btrfs.config;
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
      # The installed layout of zaros, after step 1 and after step 2 of
      # docs/installer.md.
      zarosLayouts = [
        zaros
        zarosDataBtrfs
        zarosBtrfs
      ];
      # The layouts with the data disk on Btrfs.
      dataDiskLayouts = [
        zarosDataBtrfs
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
        && lib.elem buildDir (waitsForMount host "nix-daemon");
      waitsForMount =
        host: service:
        let
          unit = host.systemd.services.${service}.unitConfig;
        in
        unit.WantsMountsFor or [ ] ++ unit.RequiresMountsFor or [ ];
      dataPartition = host: host.disko.devices.disk.storage.content.partitions.data.device;
      onDataDisk = host: path: (fileSystemOf host path).device == dataPartition host;
      # The mounts of the data disk, binds of its directories included.
      dataMounts =
        host:
        lib.filter (
          fs: fs.device == dataPartition host || lib.elem "bind" fs.options && onDataDisk host fs.device
        ) (lib.attrValues host.fileSystems);
      dockerData = host: host.virtualisation.docker.daemon.settings.data-root;
      # A service with its data on the data disk starts only once that is
      # mounted, and so does its socket: clients of a socket whose service
      # cannot start hang.
      requiresDataDisk =
        host: service: path:
        let
          requires = unit: lib.elem path (unit.unitConfig.RequiresMountsFor or [ ]);
        in
        onDataDisk host path
        && requires host.systemd.services.${service}
        && (host.systemd.sockets ? ${service} -> requires host.systemd.sockets.${service});
      # tmpfiles runs before the data disk's mounts, so whoever needs a rule on
      # the data disk applies its rules file again once the mount is there.
      # It runs them itself before it starts, or requires a unit that does.
      reappliesTmpfiles =
        host: service: name:
        let
          services = host.systemd.services;
          runs =
            unit:
            lib.any (lib.hasSuffix "systemd-tmpfiles --create /etc/tmpfiles.d/${name}.conf") (
              lib.toList (unit.serviceConfig.ExecStartPre or [ ])
              ++ lib.toList (unit.serviceConfig.ExecStart or [ ])
            );
          required = map (lib.removeSuffix ".service") (services.${service}.requires or [ ]);
        in
        runs services.${service} || lib.any (unit: services ? ${unit} && runs services.${unit}) required;
      noCow =
        host: path:
        lib.any (rules: (rules.${path}.h.argument or "") == "+C") (
          lib.attrValues host.systemd.tmpfiles.settings
        );
      systemDisk = host: {
        swapDevices = map (swap: { inherit (swap) device priority; }) host.swapDevices;
        fileSystems = lib.mapAttrs (_: fs: { inherit (fs) device fsType options; }) (
          lib.filterAttrs (
            mount: _:
            lib.elem mount [
              "/"
              "/boot"
            ]
          ) host.fileSystems
        );
      };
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
      staging = "/data/scratch/migration";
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
            assertion = lib.all (host: onDataDisk host staging) dataDiskLayouts;
            message = "The reinstall staging ${staging} must live on the data disk, which the reinstall keeps.";
          }
          {
            assertion = stagingRules == [ ];
            message = "No tmpfiles rule of zaros may create, write or clean anything in the reinstall staging ${staging}: ${
              lib.concatMapStringsSep ", " (rule: "${rule.type} ${rule.path}") stagingRules
            }.";
          }
        ];

        zaros-data-disk = mkAssertCheck "zaros-data-disk" [
          {
            assertion = lib.all (host: !host.disko.devices.disk.storage.destroy) dataDiskLayouts;
            message = "The Disko script must never destroy the data disk: the reinstall of the system disk runs it, and the staging lives there.";
          }
          {
            assertion = lib.all (
              host:
              lib.all (
                fs:
                lib.elem "nofail" fs.options
                && (
                  lib.elem "bind" fs.options
                  || lib.all (option: lib.elem option fs.options) [
                    "compress=zstd:1"
                    "noatime"
                  ]
                )
              ) (dataMounts host)
            ) dataDiskLayouts;
            message = "Every mount of the data disk must be nofail, so zaros boots without it, and its subvolumes compress=zstd:1 and noatime.";
          }
          {
            assertion = lib.all (
              host:
              requiresDataDisk host "docker" (dockerData host)
              && requiresDataDisk host "nix-daemon" host.nix.settings.build-dir
              && requiresDataDisk host "ollama" host.services.ollama.modelsDir
            ) dataDiskLayouts;
            message = "Docker, the nix-daemon and Ollama must keep their data on the data disk, and they and their sockets must start only once it is mounted.";
          }
          {
            assertion = lib.all (host: onDataDisk host host.my.orca.workspaces) dataDiskLayouts;
            message = "Orca's worktrees must live on the data disk.";
          }
          {
            assertion = lib.all (
              host: noCow host "${dockerData host}/volumes" && noCow host "/data/vm"
            ) dataDiskLayouts;
            message = "The Docker volumes, where the databases run, and the VM area must be No_COW.";
          }
          {
            assertion = lib.all (
              host:
              let
                areas = host.systemd.services.data-disk-areas;
              in
              lib.hasInfix "/etc/tmpfiles.d/data-disk.conf" areas.serviceConfig.ExecStart
              &&
                lib.sort lib.lessThan areas.unitConfig.RequiresMountsFor
                == lib.sort lib.lessThan (lib.attrNames host.systemd.tmpfiles.settings.data-disk)
              && reappliesTmpfiles host "docker" "docker"
              && reappliesTmpfiles host "ollama" "ollama"
            ) dataDiskLayouts;
            message = "The tmpfiles rules for the data disk's areas, Docker's volumes and Ollama's models must apply again once their mounts are there.";
          }
          {
            assertion = lib.all (
              host: lib.hasInfix (dataPartition zarosDataBtrfs) (host.system.preSwitchChecks.dataDiskLayout or "")
            ) zarosLayouts;
            message = "Every zaros layout must refuse to activate on the other data disk layout.";
          }
          {
            assertion = systemDisk zarosDataBtrfs == systemDisk zaros;
            message = "Step 1 must change only the data disk: zaros-data-btrfs keeps the system disk of zaros.";
          }
        ];
      };
    };
}
