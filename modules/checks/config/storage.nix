# Predicates over a host's disks for the zaros checks in ../host-policy.nix.
{ lib }:
rec {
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
}
