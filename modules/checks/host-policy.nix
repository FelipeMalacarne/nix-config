{ self, ... }:
let
  saradomin = self.nixosConfigurations.saradomin.config;
  vm = self.nixosConfigurations.saradomin-vm.config;
  zaros = self.nixosConfigurations.zaros.config;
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
      inherit (import ./config/storage.nix { inherit lib; })
        swapsToZramFirst
        fileSystemOf
        buildsOffSystemDisk
        onDataDisk
        dataMounts
        dockerData
        requiresDataDisk
        reappliesTmpfiles
        noCow
        tmpfilesRules
        staging
        reachesStaging
        ;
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
      zarosLayouts = [ zaros ];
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

        # Public DNS answers the home-lab names with saradomin's LAN address.
        # Saradomin offers only that address to the tailnet, and zaros, which
        # never leaves home, reaches it over the LAN rather than the tunnel.
        tailnet-routes = mkAssertCheck "tailnet-routes" [
          {
            assertion =
              saradomin.my.tailscale.advertiseRoutes == [
                "${saradomin.my.infrastructure.machines.saradomin.lanAddress}/32"
              ];
            message = "Saradomin must advertise only its own LAN address to the tailnet.";
          }
          {
            assertion = builtins.elem "--accept-routes=false" zaros.services.tailscale.extraSetFlags;
            message = "Zaros must refuse tailnet routes on every start.";
          }
          {
            # Both machines stay home, so they reach each other on the LAN.
            assertion =
              let
                lanOf = host: name: host.my.infrastructure.machines.${name}.lanAddress;
              in
              zaros.networking.hosts.${lanOf zaros "saradomin"} or [ ] == [ "saradomin" ]
              && saradomin.networking.hosts.${lanOf saradomin "zaros"} or [ ] == [ "zaros" ];
            message = "Zaros and saradomin must resolve each other's short name to the LAN address.";
          }
        ];

        background-caps = mkAssertCheck "background-caps" [
          {
            assertion =
              lib.all (
                name:
                let
                  runner = zaros.systemd.services."github-runner-${name}";
                  docker = lib.findFirst (p: lib.hasPrefix "docker" (lib.getName p)) { name = "none"; } runner.path;
                in
                runner.serviceConfig.Slice or null == "ci.slice" && lib.getName docker == "docker-in-ci-slice"
              ) (lib.attrNames zaros.services.github-runners)
              && !(zaros.virtualisation.docker.daemon.settings ? cgroup-parent);
            message = "Zaros's CI runners and the containers its jobs start must run in ci.slice, below the desktop, and the other containers must stay out of it.";
          }
          {
            assertion =
              zaros.systemd.slices.ci.sliceConfig.AllowedCPUs or null != null
              &&
                zaros.systemd.services.nix-daemon.serviceConfig.AllowedCPUs or null
                == zaros.systemd.slices.ci.sliceConfig.AllowedCPUs;
            message = "Zaros's CI and builds must leave the same cores to the desktop.";
          }
          {
            assertion =
              zaros.programs.gamemode.enable
              ->
                zaros.programs.gamemode.settings.custom.start or null != null
                && zaros.programs.gamemode.settings.custom.end or null != null;
            message = "On zaros, GameMode must take cores from CI while a game runs and give them back after.";
          }
        ];

        # Evaluation only: building the VM would build the layout's disk image.
        zaros-vm = mkAssertCheck "zaros-vm" [
          {
            assertion = lib.hasSuffix ".drv" zaros.system.build.vmWithDisko.drvPath;
            message = "The zaros layout must still evaluate as a vmWithDisko VM.";
          }
        ];

        # Evaluation only, as for zaros-vm.
        saradomin-disko-vm = mkAssertCheck "saradomin-disko-vm" [
          {
            assertion = lib.hasSuffix ".drv" saradomin.system.build.vmWithDisko.drvPath;
            message = "The saradomin layout must still evaluate as a vmWithDisko VM.";
          }
        ];

        saradomin-storage = mkAssertCheck "saradomin-storage" [
          {
            assertion =
              lib.attrNames saradomin.disko.devices.disk == [ "main" ]
              && lib.all (pool: !(saradomin.disko.devices.zpool or { } ? ${pool})) saradomin.my.zfs.extraPools;
            message = "Saradomin's Disko layout must declare the system disk alone, never the media pool: a reinstall would format it.";
          }
          {
            assertion = lib.elem "media" saradomin.my.zfs.extraPools;
            message = "Saradomin must import the media pool, outside the boot path.";
          }
          {
            assertion = saradomin.system.preSwitchChecks ? systemDiskLayout;
            message = "Saradomin must check the system disk's filesystem before it activates.";
          }
          {
            assertion = swapsToZramFirst saradomin;
            message = "Saradomin must swap to zram before its disk swap, which has an explicit lower priority, with swappiness above 100.";
          }
          {
            assertion =
              lib.all (path: saradomin.my.zfs.dailySnapshots ? ${(fileSystemOf saradomin path).device})
                [
                  "/"
                  "/var/lib"
                  "/var/lib/rancher/k3s/server"
                ];
            message = "Saradomin must snapshot daily the datasets of /, /var/lib and the k3s server state.";
          }
          {
            assertion = saradomin.my.zfs.dailySnapshots."rpool/k8s".recursive or false;
            message = "Saradomin must snapshot every OpenEBS volume under rpool/k8s daily.";
          }
          {
            assertion = lib.all (
              dataset:
              lib.any (command: command.source == dataset && !lib.hasPrefix "rpool/" command.target) (
                lib.attrValues saradomin.services.syncoid.commands
              )
            ) (lib.attrNames saradomin.my.zfs.dailySnapshots);
            message = "Saradomin must replicate every snapshotted dataset off the SSD: the app configs live only there.";
          }
          {
            # Pods are the only scrapers; the host names their bridge. Physical
            # interfaces (en*, wl*, eth*) and the tailnet's must not carry any
            # exporter. The ZFS and SMART exporters carry the pool and disk health
            # that Grafana alerts on, so both must run.
            assertion =
              let
                exporters = saradomin.services.prometheus.exporters;
                interfaces = saradomin.networking.firewall.interfaces;
                opensPort =
                  exporter:
                  lib.attrNames (lib.filterAttrs (_: rules: lib.elem exporter.port rules.allowedTCPPorts) interfaces);
                reachesOutside =
                  name:
                  name == saradomin.services.tailscale.interfaceName
                  || lib.any (prefix: lib.hasPrefix prefix name) [
                    "en"
                    "wl"
                    "eth"
                  ];
                listed = saradomin.my.prometheus.exporters;
                scoped =
                  exporter:
                  opensPort exporter != [ ]
                  && !lib.any reachesOutside (opensPort exporter)
                  && !lib.elem exporter.port saradomin.networking.firewall.allowedTCPPorts
                  && !exporter.openFirewall;
              in
              lib.all (name: lib.elem name listed) [
                "zfs"
                "smartctl"
              ]
              && lib.all (name: scoped exporters.${name}) listed;
            message = "Saradomin must run the ZFS and SMART exporters, each open only on a pod network interface, never globally, on a physical interface or on the tailnet.";
          }
          {
            # Every volume lives in an OpenEBS ZFS class.
            assertion = lib.hasInfix "--disable=local-storage" saradomin.systemd.services.k3s.serviceConfig.ExecStart;
            message = "Saradomin's k3s must not deploy the local-path provisioner.";
          }
          {
            # The scheduler would otherwise promise all of the RAM to the pods.
            assertion =
              let
                reserved = saradomin.my.k3s.systemReservedMemory;
              in
              reserved != null
              && saradomin.services.k3s.extraKubeletConfig.systemReserved.memory or null == toString reserved
              && lib.hasInfix "--kubelet-arg=config=" saradomin.systemd.services.k3s.serviceConfig.ExecStart;
            message = "Saradomin's k3s must pass its kubelet a memory reservation for the host.";
          }
        ];

        zaros-storage = mkAssertCheck "zaros-storage" [
          {
            assertion = lib.all swapsToZramFirst zarosLayouts;
            message = "Zaros must swap to zram before its disk swap, which has an explicit lower priority, with swappiness above 100.";
          }
          {
            assertion = lib.all buildsOffSystemDisk zarosLayouts;
            message = "Zaros's nix-daemon must build on a disk other than the system disk and wait for its mount.";
          }
          {
            assertion = lib.all (host: onDataDisk host staging) zarosLayouts;
            message = "The reinstall staging ${staging} must live on the data disk, which the reinstall keeps.";
          }
          {
            assertion = stagingRules == [ ];
            message = "No tmpfiles rule of zaros may create, write or clean anything in the reinstall staging ${staging}: ${
              lib.concatMapStringsSep ", " (rule: "${rule.type} ${rule.path}") stagingRules
            }.";
          }
          {
            assertion = lib.all (host: !host.disko.devices.disk.storage.destroy) zarosLayouts;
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
            ) zarosLayouts;
            message = "Every mount of the data disk must be nofail, so zaros boots without it, and its subvolumes compress=zstd:1 and noatime.";
          }
          {
            assertion = lib.all (
              host:
              requiresDataDisk host "docker" (dockerData host)
              && requiresDataDisk host "nix-daemon" host.nix.settings.build-dir
              && requiresDataDisk host "ollama" host.services.ollama.modelsDir
            ) zarosLayouts;
            message = "Docker, the nix-daemon and Ollama must keep their data on the data disk, and they and their sockets must start only once it is mounted.";
          }
          {
            assertion = lib.all (host: onDataDisk host host.my.orca.workspaces) zarosLayouts;
            message = "Orca's worktrees must live on the data disk.";
          }
          {
            assertion = lib.all (
              host:
              lib.all (
                name:
                requiresDataDisk host "github-runner-${name}" host.my.githubActionsRunner.workRoot
                && reappliesTmpfiles host "github-runner-${name}" "github-actions-runner"
              ) (lib.attrNames host.services.github-runners)
            ) zarosLayouts;
            message = "The CI runners' checkouts and caches must live on the data disk, and each runner must start only once it is mounted and its work directory exists.";
          }
          {
            assertion = lib.all (
              host: noCow host "${dockerData host}/volumes" && noCow host "/data/vm"
            ) zarosLayouts;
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
            ) zarosLayouts;
            message = "The tmpfiles rules for the data disk's areas, Docker's volumes and Ollama's models must apply again once their mounts are there.";
          }
          {
            assertion = lib.all (host: host.system.preSwitchChecks ? dataDiskLayout) zarosLayouts;
            message = "Every zaros layout must check the data disk's filesystem before it activates.";
          }
          {
            assertion = lib.all (host: host.system.preSwitchChecks ? systemDiskLayout) zarosLayouts;
            message = "Every zaros layout must check the system disk's filesystem before it activates.";
          }
        ];
      };
    };
}
