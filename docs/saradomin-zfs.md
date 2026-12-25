# Saradomin on ZFS

Saradomin keeps everything on one ext4 filesystem on its SSD: the system,
k3s, the persistent volumes and the media in `/data`. This runbook moves it
to two ZFS pools without losing the host state, the k3s CA or the Postgres
data (FEL-159). Its five phases each end in a state that works on its own.
Phases 1 and 3 each erase a disk; run each only with Felipe's OK at the
time.

## The layout

| Disk | by-path | Pool | Holds |
| --- | --- | --- | --- |
| SSD BIWIN 476.9 GB | `pci-0000:00:17.0-ata-2.0` | `rpool` | The system, k3s and the volumes of the `ssd` and `ssd-db` classes |
| HDD Toshiba MQ04UBB400 4 TB, USB 3 | `pci-0000:00:14.0-usb-0:2:1.0-scsi-0:0:0:0` on 14 December 2026 | `media` | The volumes of the `hdd` class: the media library |

`hosts/saradomin/disk.nix` declares the SSD alone: a 1 GiB ESP, 8 GiB
of swap and `rpool` on the rest, with `ashift=12`, `compression=lz4`,
`atime=off`, `xattr=sa`, `acltype=posixacl` and `mountpoint=none`. The
`media` pool is created by hand, once, by the commands below. A reinstall
runs the Disko script, which then never formats the HDD.

| Dataset | Mount point | Notes |
| --- | --- | --- |
| `rpool/root` | `/` | Daily snapshots |
| `rpool/nix` | `/nix` | |
| `rpool/var` | `/var/lib` | Daily snapshots |
| `rpool/log` | `/var/log` | |
| `rpool/rancher/server` | `/var/lib/rancher/k3s/server` | The k3s datastore and CA, daily snapshots |
| `rpool/rancher/agent` | `/var/lib/rancher/k3s/agent` | Container images |
| `rpool/k8s` | none | `quota=300G`, snapshots included; parent of the OpenEBS volumes, recursive daily snapshots |
| `rpool/reserved` | none | `refreservation=30G`; nothing writes to it |

The mounted datasets use `mountpoint=legacy`, so NixOS mounts them through
`fileSystems` and orders `/var/lib` before `/var/lib/rancher/k3s/...`.
Sanoid takes a snapshot of the datasets above once a day and keeps seven.
Syncoid copies them to `media/replicas` every day; see phase 5.

The `zfs` feature (`modules/features/system/zfs/`) sets the rest:

- The host ID is `c9f0eb3c`, the first 8 hex characters of saradomin's
  `/etc/machine-id`. ZFS records it in every pool, and phase 3 keeps the
  machine ID.
- The ARC takes at most 3 GiB of the 16 GiB. The kubelet keeps 2 GiB from the
  pods for the host (`my.k3s.systemReservedMemory`), less than the ARC, so the
  pods' requests and a job of the Actions runner still fit; ZFS shrinks the ARC
  under memory pressure. k3s copies the kubelet configuration to
  `/var/lib/rancher/k3s/agent/etc/kubelet.conf.d/10-cli-config.conf` and never
  deletes it: after a rollback, remove that file and restart k3s, or the
  reservation stays.
- ZFS scrubs every pool monthly and trims weekly. smartd watches every disk.
- The `media` pool is imported after the boot pools are mounted, and nothing
  waits for it. Without the USB disk, `zfs-import-media.service` tries for
  about a minute and fails alone; saradomin boots and k3s starts. Only the
  pods with a volume on `media` stay pending. Nothing retries the import:
  once the USB disk is back, run
  `sudo systemctl restart zfs-import-media.service`.
- `media` has `failmode=continue`. If the USB disk drops while the pool is
  imported, new writes fail with EIO instead of blocking every `zfs` and
  `zpool` command, including those of the OpenEBS agent.
- Saradomin never forces an import. A pool last imported under another host
  ID needs `zpool import -f`, once, by hand.

Until 17 December 2026, two outputs existed: `saradomin` on the installed
ext4 layout and `saradomin-zfs` on the ZFS layout. The ZFS layout is now
`saradomin`'s own, with zram as its main swap, and `saradomin` refuses to
activate unless the running `/` is ZFS.

### Rehearse the layout in a VM

On zaros, boot `saradomin` in QEMU without a network beyond the host:

```sh
TMPDIR=/data/vm \
  nix run .#nixosConfigurations.saradomin.config.system.build.vmWithDisko
ssh -p 2223 felipe@localhost
```

The VM has no media disk, so `zfs-import-media.service` fails there, as it
does on saradomin without the USB disk. smartd fails too: QEMU's disks have
no SMART. Disko's VM forces the import of every pool, unlike saradomin.

`nixos-anywhere --vm-test` cannot rehearse this layout: its test disks have a
fixed size of 4 GiB, too small for the swap and the reservation.

Phase 3 was rehearsed end to end on 15 December 2026, in a QEMU VM started
from the `saradomin` output with fake host state. An AHCI controller at PCI
address `00:17.0` with the disk on its second port gives the disk the by-path
name `pci-0000:00:17.0-ata-2.0`. In that VM, `zpool status` counts one or two
read errors at every boot: smartd sends a SMART command that QEMU's AHCI
rejects, and QEMU aborts the queued reads with it. ZFS reads them again, and
the errors come from QEMU, not from the layout.

## Phase 1: ZFS on the running system

### 1.0 Boot the newest generation without ZFS

On 14 December 2026, saradomin ran kernel 6.18.46 from a system that is no
longer in its profile, and none of the generations in its boot menu had
booted. Boot the newest one first, so that phase 1 has a way back that is
known to boot. Before the reboot, add the running system to the profile
again, so the boot menu keeps it if the newest generation fails:

```sh
uname -r
booted=$(readlink -f /run/booted-system)
newest=$(readlink -f /nix/var/nix/profiles/system)
sudo nix-env -p /nix/var/nix/profiles/system --set "$booted" &&
  sudo nix-env -p /nix/var/nix/profiles/system --set "$newest" &&
  sudo "$newest/bin/switch-to-configuration" boot &&
  sudo bootctl list --no-pager
```

Go on only if `bootctl` lists a generation with the running kernel and the
newest generation, with a later number, as the default. Then reboot:

```sh
sudo reboot
```

Once saradomin is back, check it:

```sh
uname -r
readlink -f /run/booted-system /nix/var/nix/profiles/system
readlink /nix/var/nix/profiles/system
systemctl --failed --no-pager
systemctl is-active k3s.service blocky.service tailscaled.service
sudo k3s kubectl get nodes
tailscale status | head -n 3
```

Go on only if all of these are true:

- Both `readlink -f` lines print the same path.
- k3s, Blocky and Tailscale are `active`, the node is `Ready`, and Tailscale
  is connected as saradomin.

Write down the generation number in `system-<N>-link`. Generation N is the
way back for the rest of phase 1. Also write down the units that
`systemctl --failed` lists: they failed before ZFS.

If the newest generation does not boot or fails a check, select the
generation with the old kernel in the boot menu and stop here. The weekly
garbage collection deletes generations older than 7 days except the current
one, so run step 1.1 within the week.

### 1.1 Boot the transition system

The `saradomin` output on the ext4 layout loads ZFS, imports `media` when it
exists and runs smartd. Its kernel may differ from the running one, and only
the new kernel has the ZFS module, so boot into it rather than switch. On
saradomin, from an up-to-date checkout of `main`:

```sh
make boot HOST=saradomin
sudo reboot
```

The reboot also proves that saradomin boots without the `media` pool, which
does not exist yet. Once saradomin is back, check it:

```sh
hostid
cat /sys/module/zfs/parameters/zfs_arc_max
systemctl --failed --no-pager
journalctl -b -u zfs-import-media.service -o cat | grep -F "cannot import 'media'"
systemctl is-active k3s.service
```

Go on only if all of these are true:

- `hostid` prints `c9f0eb3c`.
- `zfs_arc_max` is `3221225472`.
- `systemctl --failed` lists `zfs-import-media.service` and no unit that
  step 1.0 did not list.
- `grep` prints `cannot import 'media': no such pool available`.
- k3s is `active`.

To go back, select generation N of step 1.0 in the boot menu, or run
`make rollback HOST=saradomin`, which makes generation N the default again,
and reboot.

### 1.2 Check the 4 TB disk

Creating the pool erases the 4 TB disk. Felipe authorized erasing it on
14 December 2026; it then held an ext4 filesystem labeled `hd4tb`. It may also
hold `migration.luks`, the optional staging copy of zaros's reinstall,
which `docs/installer.md` step 2.5 deletes. Look at the disk first. Its
by-path name depends on the USB port, so take it from the listing:

```sh
ls -l /dev/disk/by-path/ | grep usb
disk=/dev/disk/by-path/pci-0000:00:14.0-usb-0:2:1.0-scsi-0:0:0:0   # as listed
lsblk -o NAME,SIZE,MODEL,TRAN,FSTYPE,LABEL,MOUNTPOINTS "$disk"
sudo mkdir -p /mnt/hd4tb &&
  sudo mount -o ro LABEL=hd4tb /mnt/hd4tb &&
  sudo ls -la /mnt/hd4tb; sudo umount /mnt/hd4tb && sudo rmdir /mnt/hd4tb
```

Go on only if all of these are true:

- `lsblk` shows one disk, `TOSHIBA MQ04UBB400`, 3.6T, transport `usb`, with
  the `hd4tb` partition and no mount point.
- The `ls` lists nothing that anyone still needs.

### 1.3 Create the media pool

`media/k8s` is the parent of the `hdd` class's volumes, and `media/reserved`
keeps 200 GiB, about 5 %, free for ZFS and for deletes. The pool and its
datasets mount nowhere; OpenEBS mounts each volume. The `hdd` class sets
`recordsize=1M` on its volumes. `failmode=continue` keeps a lost USB disk
from blocking the `zfs` commands; see [The layout](#the-layout).

```sh
: "${disk:?}" &&
  sudo wipefs --all "${disk}-part1" "$disk" &&
  sudo zpool create -o ashift=12 -o failmode=continue \
    -O compression=lz4 -O atime=off -O xattr=sa -O acltype=posixacl -O mountpoint=none \
    media "$disk" &&
  sudo zfs create -o mountpoint=none media/k8s &&
  sudo zfs create -o mountpoint=none -o refreservation=200G media/reserved &&
  echo MEDIA-OK
```

Then check that the import service takes the pool at boot. Export the pool
and let the service import it:

```sh
sudo zpool export media &&
  sudo systemctl restart zfs-import-media.service &&
  zpool status media &&
  zpool get -H -o value failmode media &&
  zfs list -r -o name,mountpoint,refreservation,compression media
```

Go on only if the first block printed `MEDIA-OK`, the pool is `ONLINE`, its
failmode is `continue` and `zfs list` shows `media`, `media/k8s` and `media/reserved` with mount point
`none`. If `zpool create` fails, nothing else changed: read its error and
run the block again.

To go back, `sudo zpool destroy media` frees the disk. Its old content is
gone either way.

### 1.4 Move the media to the `media-library` volume

This step belongs to the gielinor pull request that installs OpenEBS ZFS
LocalPV, its `ssd`, `ssd-db` and `hdd` classes, the snapshot controller and
the `media-library` volume in the `hdd` class. That pull request also
defines how the media apps stop and how `/data` is copied. The copy has to
keep the hard links between `/data/downloads` and `/data/media`, so it
copies `/data` in one pass, with hard links, while nothing writes to it.

Once every media app mounts `media-library` and the library is checked,
the `/data` directories leave `hosts/saradomin/storage.nix`. Done: the copy
of 15 December 2026 moved 260 GB with every hard link, and the media apps,
the file browser and Aerofoil run on the volume. Phase 3 erased the old
`/data` with the SSD, and the rules left on 17 December 2026.

## Phase 2: stage on the media pool

The reinstall erases the SSD. Before it, stage on `media` what the new system
needs. The staging is a dataset mounted at `/mnt/staging`:

```sh
sudo zfs create -o mountpoint=/mnt/staging media/staging
```

`zfs-import-media.service` mounts it again at every boot. Stage four things:

- `host/`: the host state that phase 3 copies into the new system, as a
  tree rooted at `/`.
- `home/`: all of `/home/felipe`, with `docker/arcane`, `.claude`, `.config`
  and `.zsh_history`. Phase 4 restores it.
- `postgres/`: a dump of the CNPG cluster. The gielinor pull request defines
  how to take it and how to restore it.
- `pvcs/`: the volumes of the `local-path` class, which k3s keeps in
  `/var/lib/rancher/k3s/storage`. The gielinor pull request defines how to
  stop the apps that write to them; copy them only once nothing does.

Copy the host state. In `/var/lib/rancher/k3s/server`, `tls` holds the
cluster CA, `cred` the server and agent passwords in `passwd` and the
kubeconfigs of the k3s components, and `token` the cluster token, which k3s
writes from the CA and `cred/passwd`. With the three, the new k3s server
keeps its CA and its token, and existing kubeconfigs stay valid. Without
`cred`, k3s generates a new token, and its first start fails: it writes those
kubeconfigs only when it generates their certificates, which `tls` already
holds. Every later start then fails with `bootstrap data already found and
encrypted with different token`.

```sh
sudo rsync -aHAX --relative /var/lib/sops-age /etc/ssh/ssh_host_* /etc/machine-id \
  /var/lib/nixos /var/lib/tailscale \
  /var/lib/rancher/k3s/server/tls /var/lib/rancher/k3s/server/cred \
  /var/lib/rancher/k3s/server/token \
  /mnt/staging/host/
```

The reinstall erases the rest of the SSD's state on purpose:

- `/var/lib/ai-memory`, of a feature removed in 52aa03f.
- `/var/lib/AdGuardHome` and `/var/lib/private/AdGuardHome`: Blocky replaced
  AdGuard Home.
- `/var/lib/docker`: Docker is no longer in saradomin's configuration.
- The rest of `/var/lib`, such as `kubelet`, `cni`, `systemd` and the k3s
  datastore, which the new system and k3s create again, empty.

Then copy the home and the volumes, and check that each copy is complete. A
check prints nothing when its copy is:

```sh
sudo rsync -aHAX --numeric-ids /home/felipe /mnt/staging/home/ &&
  sudo rsync -aHAXn --numeric-ids --itemize-changes /home/felipe /mnt/staging/home/
sudo rsync -aHAX /var/lib/rancher/k3s/storage /mnt/staging/pvcs/ &&
  sudo rsync -aHAXn --itemize-changes /var/lib/rancher/k3s/storage /mnt/staging/pvcs/
```

The home check may list files that the running session writes, such as
`.zsh_history`; run the home copy again just before phase 3. Go on only if
the dump is in `postgres/`, the volumes check printed nothing, and this lists
every file:

```sh
host=/mnt/staging/host
sudo ls -l "$host/var/lib/sops-age/keys.txt" "$host"/etc/ssh/ssh_host_* "$host/etc/machine-id" \
  "$host/var/lib/nixos/uid-map" "$host/var/lib/nixos/gid-map" \
  "$host/var/lib/rancher/k3s/server/token" "$host/var/lib/rancher/k3s/server/tls/server-ca.crt" \
  "$host/var/lib/rancher/k3s/server/cred/passwd"
sudo ls -d "$host/var/lib/tailscale" /mnt/staging/home/felipe/docker/arcane
sudo ls -l /mnt/staging/home/felipe/.zsh_history
```

Also check that the SOPS age key, whose public key is `&main` in
`.sops.yaml`, has a copy off saradomin, for example on the macbook or in
Bitwarden. It is the only key that decrypts this repository's secrets.

## Phase 3: reinstall the SSD

nixos-anywhere, run from zaros, boots saradomin into a NixOS installer in RAM
with kexec, runs the Disko script of `saradomin` on the SSD, installs
the system, copies the staged host state into it and reboots. A deploy with
`nixos-rebuild --target-host felipe@saradomin` does not work: saradomin's
nix-daemon trusts only root. nixos-anywhere logs in as `felipe` and runs the
kexec with `sudo`, which asks for the password, so run it in a terminal. The
installer accepts `felipe`'s SSH keys for root and keeps saradomin's SSH host
keys and network addresses. From then on, nixos-anywhere logs in as root.

### 3.1 Put the host state on a tmpfs on zaros

nixos-anywhere copies `--extra-files` into the new system as root, with the
modes of the source files, so the files may belong to `felipe` on zaros. Keep
them in `/run/user/<uid>`, the tmpfs that only `felipe` can read, and delete
them after the install. On saradomin, pack the staged state into a file only
`felipe` can read:

```sh
sudo tar -C /mnt/staging/host -cpf /mnt/staging/host.tar . &&
  sudo chown felipe /mnt/staging/host.tar && sudo chmod 0600 /mnt/staging/host.tar
```

On zaros:

```sh
extra=/run/user/$(id -u)/fel159-extra
findmnt -n -o FSTYPE --target "/run/user/$(id -u)" &&
  mkdir -m 0700 "$extra" &&
  ssh saradomin cat /mnt/staging/host.tar | tar -C "$extra" -xpf - &&
  ls -la "$extra/etc/machine-id" "$extra/var/lib/sops-age/keys.txt" \
    "$extra/var/lib/rancher/k3s/server/tls/server-ca.crt"
```

Go on only if `findmnt` printed `tmpfs`, `ls` lists the three files and
`keys.txt` is not empty.

### 3.2 Boot the installer

Run the kexec phase alone. It erases nothing, and a power cycle returns to the
installed system. nixos-anywhere 1.13.0 defaults to the `nixos-25.05` kexec
image; use the `nixos-26.11` one, whose ZFS is closer to the 2.4 that the
Disko script runs. From a checkout of this repository on zaros:

```sh
kexec=https://github.com/nix-community/nixos-images/releases/download/nixos-26.11/nixos-kexec-installer-noninteractive-x86_64-linux.tar.gz
nix run --inputs-from . nixpkgs#nixos-anywhere -- \
  --flake .#saradomin --target-host felipe@saradomin \
  --kexec "$kexec" --phases kexec
```

Then look at the disks and the ZFS module in the installer:

```sh
ssh root@saradomin 'cat /sys/module/zfs/version; zpool list; ls -l /dev/disk/by-path/;
  lsblk -o NAME,SIZE,MODEL,TRAN,FSTYPE,MOUNTPOINTS'
```

Go on only if all of these are true:

- The ZFS module version starts with `2.4`.
- `zpool list` prints `no pools available`: the installer has not imported
  `media`.
- `pci-0000:00:17.0-ata-2.0` is the `BIWIN SA80V4M10-512G` of 476.9G.

Otherwise power-cycle saradomin, which boots the installed system again.

### 3.3 Erase and install

The new system never forces an import, so its initrd imports `rpool` only if
the pool was exported or was last imported under the host ID `c9f0eb3c`. The
installer has its own host ID, `8425e349`, and the `reboot` phase of
nixos-anywhere 1.13.0 runs `zpool export -a || true`, which hides a failed
export. So give the installer saradomin's host ID before the Disko script
creates `rpool`, and export the pool by hand before the reboot.

Set the host ID. The installer's `/etc/hostid` comes from its configuration
and may be a link into its read-only store, so replace it with a file:

```sh
ssh root@saradomin 'rm -f /etc/hostid && zgenhostid c9f0eb3c && hostid'
```

Go on only if `hostid` prints `c9f0eb3c`. Then erase and install, without the
`reboot` phase. The Disko script erases only `pci-0000:00:17.0-ata-2.0`: the
`disko` phase first destroys what is on that disk, then creates and mounts
the layout.

```sh
extra=/run/user/$(id -u)/fel159-extra
nix run --inputs-from . nixpkgs#nixos-anywhere -- \
  --flake .#saradomin --target-host root@saradomin \
  --extra-files "$extra" --phases disko,install
```

If it stops before the `disko` phase, nothing is erased: power-cycle
saradomin. If it stops after it, the old system is gone. Run the same command
again, from step 3.2 if the installer is gone, or reinstall the ext4 layout with `--flake .#saradomin`
from a commit before 17 December 2026 and restore it from `/mnt/staging`. The installer ISO of `docs/installer.md`
is the fallback when kexec fails.

If `nixos-install` stops on the pre-switch check (`This configuration mounts
/ as zfs, but the running / is ...`), run it again on the installer without
the check. `NIXOS_NO_CHECK=1` set on zaros does not reach it: nixos-anywhere
1.13.0 exports the variable on the installer, where it is not set.

```sh
system=$(nix eval --raw .#nixosConfigurations.saradomin.config.system.build.toplevel)
ssh root@saradomin \
  "NIXOS_NO_CHECK=1 nixos-install --no-root-passwd --no-channel-copy --system $system"
```

Then export `rpool` and read the host ID in its label:

```sh
ssh root@saradomin 'umount -R /mnt; swapoff -a; zpool export rpool; zpool list;
  zdb -l /dev/disk/by-partlabel/disk-main-rpool | grep -m 1 -w hostid'
```

Go on only if `zpool list` prints `no pools available` and `zdb` prints
`hostid: 3388009276`, which is `0xc9f0eb3c`. A failed export does not change
the exit code of the block, and `zdb` still prints the host ID, so only
`zpool list` shows it. If the export fails, read its error, fix what holds
the pool, and run the block again. The installer has neither `fuser` nor
`lsof`; this lists the processes whose working directory or open files are
under `/mnt`:

```sh
ssh root@saradomin 'ls -l /proc/[0-9]*/cwd /proc/[0-9]*/fd/* 2>/dev/null | grep -F " /mnt"'
```

Then reboot:

```sh
ssh root@saradomin reboot
```

If the first boot stops in the initrd because it cannot import `rpool`, add
`zfs_force=1` to the kernel command line in the boot menu, once.

On the first boot, the firmware started another disk's boot loader: the new
ESP had no NVRAM boot entry yet. Choosing the SSD in the firmware boot menu
fixed it.

Once saradomin is back, delete the copies of the host state outside the
staging:

```sh
rm -r "/run/user/$(id -u)/fel159-extra"
ssh saradomin rm /mnt/staging/host.tar
```

## Phase 4: restore

### 4.1 Check the new system

```sh
hostid
zpool status
findmnt -t zfs -o TARGET,SOURCE
systemctl --failed
swapon --show
host=/mnt/staging/host
for f in "$host/var/lib/sops-age/keys.txt" "$host"/etc/ssh/ssh_host_* "$host/etc/machine-id" \
  "$host/var/lib/rancher/k3s/server/token" "$host/var/lib/rancher/k3s/server/tls/server-ca.crt" \
  "$host/var/lib/rancher/k3s/server/cred/passwd"; do
  sudo cmp "$f" "/${f#"$host/"}"
done
sudo ls /run/secrets
tailscale status | head -n 3
```

Go on only if all of these are true:

- `hostid` prints `c9f0eb3c`.
- `zpool status` shows `rpool` and `media` `ONLINE`.
- `findmnt` shows the mounts of the table above and `/mnt/staging`.
- `systemctl --failed` lists no unit.
- `swapon` shows zram above the swap partition.
- `cmp` prints nothing, `/run/secrets` lists the secrets and Tailscale is
  connected as saradomin.

After the reinstall, `cmp` with `sudo` matched all 10 identity files.

A nix-config pull request made the ZFS layout `saradomin`'s own on
17 December 2026, as zaros did for Btrfs. Activate it as usual:

```sh
make switch HOST=saradomin
```

### 4.2 Restore the home

The home does not go through `--extra-files`: nixos-anywhere extracts those
with `tar --no-same-owner`, so every file would belong to root. Copy it back
from the staging instead. `--ignore-existing` keeps the files that Home
Manager already linked on the new system:

```sh
sudo rsync -aHAX --numeric-ids --ignore-existing \
  /mnt/staging/home/felipe/ /home/felipe/ &&
  sudo rsync -aHAXn --numeric-ids --ignore-existing --itemize-changes \
    /mnt/staging/home/felipe/ /home/felipe/
ls -la /home/felipe/docker/arcane /home/felipe/.zsh_history
```

Go on only if the check printed nothing and `ls` shows `felipe` as the owner.

### 4.3 Bring the cluster back

k3s starts with the staged CA, passwords and token and an empty datastore. A
kubeconfig from before the reinstall still connects. The gielinor pull request
brings the apps back: OpenEBS and its classes first, then each app with its
volumes from `/mnt/staging/pvcs` in the new classes, one app at a time, and
the CNPG cluster restored from `/mnt/staging/postgres`.

Once no volume is left in the `local-path` class, k3s runs with
`--disable=local-storage` (`my.k3s.disable` in
`hosts/saradomin/storage.nix`), and deletes the provisioner and its class.
On 17 December 2026, every volume was in `ssd`, `ssd-db`, `ssd-shared` or
`hdd`:

```sh
kubectl --context=saradomin get pv -o custom-columns=NAME:.metadata.name,SC:.spec.storageClassName
```

## Phase 5: replicas and cleanup

### 5.1 The replica on the media pool

The 320 GB HDD, meant for a `tank` replica pool, was removed from saradomin
on 16 December 2026. Felipe chose a dataset on the `media` pool instead:
`media/replicas`. It protects against the loss of the SSD. CNPG also archives
Postgres to R2, but the app configs, such as those of Home Assistant, n8n,
the *arr apps and Grafana, live only on the SSD.

`my.zfs.replica.target` in `hosts/saradomin/disk.nix` sets the target.
The `zfs` feature then replicates every dataset that sanoid snapshots, with
syncoid:

| Dataset | Replica | Unit |
| --- | --- | --- |
| `rpool/k8s` and every volume under it | `media/replicas/rpool-k8s` | `syncoid-rpool-k8s.service` |
| `rpool/rancher/server` | `media/replicas/rpool-rancher-server` | `syncoid-rpool-rancher-server.service` |
| `rpool/root` | `media/replicas/rpool-root` | `syncoid-rpool-root.service` |
| `rpool/var` | `media/replicas/rpool-var` | `syncoid-rpool-var.service` |

- Sanoid runs in UTC and takes the daily snapshots at 00:00 UTC. The syncoid
  units run at 00:30 UTC, 21:30 in São Paulo, one at a time. A run missed
  while saradomin was off starts at the next boot, after sanoid and the
  import of `media`.
- Syncoid sends only sanoid's `autosnap_` snapshots. It takes no snapshot of
  its own, and it has no permission to take or destroy one on `rpool`.
- `rpool/k8s` is replicated recursively, so a new volume follows from its
  first daily snapshot on.
- The replicas never mount. Syncoid sends no properties, so each replica
  inherits `mountpoint=none` from `media/replicas`, never the `legacy` mount
  point of its source, and it receives them with `-u`. A run stops before it
  sends anything if `media/replicas` has another mount point.
- Sanoid keeps 30 days of daily snapshots of each replica, against 7 on the
  SSD. The replicated datasets hold under 10 GB, and `media` has about 3 TB
  free, so a month of history costs little. The Prometheus and Loki volumes
  change the most each day, so their snapshots take the most space on the
  HDD. That costs only HDD space.
- Syncoid runs as the `syncoid` user. Each unit grants it `hold,send` on its
  source and `create,mount,receive,rollback` on its replica, or on
  `media/replicas` before the first run, and takes them back when it ends.
  The units run one at a time because of that: a unit that ends would take
  back the permissions on `media/replicas` that another's first run uses.
- Without `media/replicas`, for example while the USB disk is missing, every
  unit fails before it sends anything, and `systemctl --failed` lists it.
  Nothing is written elsewhere. Sanoid keeps taking its snapshots on the SSD.

Three cases need a hand:

- A volume created after the day's snapshot has no snapshot yet. If it is
  created between 00:00 and 00:30 UTC, that night's `syncoid-rpool-k8s` run
  fails for it alone; the next run copies it.
- If a replica falls more than 7 days behind, for example after the USB disk
  was away for a week, the SSD no longer has its newest snapshot, and its
  unit fails. Rename the old replica with `sudo zfs rename`, start the unit
  for a full copy, then destroy the old replica.
- The replica of a deleted volume stays, with its last 30 snapshots. Destroy
  it with `sudo zfs destroy -r` once the volume is no longer needed.

### 5.2 Create the target

`media/replicas` must exist before the first run. Like `media/k8s` in step
1.3, it is created once, by hand: Disko does not manage the `media` pool. A
unit that created it would run at every boot for a step needed once, and
would have to wait for the import of `media` itself. The syncoid units
already check the target, so a missing one fails visibly.

```sh
sudo zfs create -o mountpoint=none media/replicas &&
  zfs get -H -o value mountpoint media/replicas
```

Go on only if it prints `none`.

### 5.3 Activate and run the first replication

The volumes restored on 16 December have no snapshot until the daily
snapshot of 00:00 UTC on 18 December, 21:00 on 17 December in São Paulo.
Activate the configuration, as in step 4.1:

```sh
make switch HOST=saradomin
systemctl list-timers 'syncoid-*' --no-pager
```

Go on only if four `syncoid-*` timers are listed. Then check that every
dataset to replicate has a daily snapshot. This prints nothing when they all
do:

```sh
for ds in rpool/root rpool/var rpool/rancher/server $(zfs list -H -o name -r rpool/k8s); do
  zfs list -H -t snapshot -o name -d 1 "$ds" | grep -q '@autosnap_' || echo "no snapshot: $ds"
done
```

Run the first replication by hand rather than wait for the timers. The
command returns once the four units have run, one at a time:

```sh
sudo systemctl start syncoid-rpool-k8s.service syncoid-rpool-rancher-server.service \
  syncoid-rpool-root.service syncoid-rpool-var.service
systemctl --failed --no-pager
journalctl -u 'syncoid-*' --since today -o cat --no-pager | tail -n 30
zfs list -r -t all -o name,used,mountpoint,mounted media/replicas
zfs list -H -t snapshot -o name -r rpool | grep -v '@autosnap_'
```

Go on only if all of these are true:

- `systemctl --failed` lists no `syncoid-*` unit.
- `zfs list` shows the four replicas of 5.1, a replica of each volume under
  `media/replicas/rpool-k8s`, and each with the newest `autosnap_` snapshot of
  its source.
- Every filesystem under `media/replicas` shows mount point `none` and
  `mounted` `no`.
- The last command prints nothing: syncoid took no snapshot on `rpool`.

If a unit fails, read its journal with
`journalctl -u syncoid-rpool-k8s.service -o cat`. Running it again is safe:
a run sends only what the replica lacks.

### 5.4 Test a restore

Restore one small volume from its replica into a scratch dataset, then
compare it with the same snapshot on the SSD. Neither step touches the live
volume. Pick a volume of a few MB from the listing:

```sh
zfs list -r -o name,used media/replicas/rpool-k8s
pv=pvc-...   # as listed
snap=$(zfs list -H -t snapshot -o name -s creation "media/replicas/rpool-k8s/$pv" |
  tail -n 1 | cut -d @ -f 2)
echo "$snap"
```

`rpool/restore-test` receives the replica, and `rpool/restore-source` is a
clone of the same snapshot on the SSD:

```sh
: "${pv:?}" "${snap:?}" &&
  sudo zfs send "media/replicas/rpool-k8s/$pv@$snap" |
  sudo zfs receive -u -o mountpoint=/mnt/restore/replica rpool/restore-test &&
  sudo zfs mount rpool/restore-test &&
  sudo zfs clone -o mountpoint=/mnt/restore/source "rpool/k8s/$pv@$snap" rpool/restore-source &&
  sudo diff -r --no-dereference /mnt/restore/source /mnt/restore/replica &&
  sudo ls -la /mnt/restore/replica &&
  echo RESTORE-OK
```

Go on only if it prints `RESTORE-OK` and `ls` lists the app's files. Then
delete both. The clone holds the SSD snapshot, which sanoid cannot prune while
it exists:

```sh
sudo zfs destroy rpool/restore-source &&
  sudo zfs destroy -r rpool/restore-test &&
  sudo rmdir /mnt/restore/source /mnt/restore/replica /mnt/restore
```

### 5.5 Delete the staging

The staging holds the SOPS age key and the SSH host keys. Delete it once the
apps run from their new volumes and the CNPG cluster is restored:

```sh
sudo zfs destroy -r media/staging
```
