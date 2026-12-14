# Saradomin on ZFS

Saradomin keeps everything on one ext4 filesystem on its SSD: the system,
k3s, the persistent volumes and the media in `/data`. This runbook moves it
to three ZFS pools without losing the host state, the k3s CA or the Postgres
data (FEL-159). Its five phases each end in a state that works on its own.
Phases 1, 3 and 5 each erase a disk; run each only with Felipe's OK at the
time.

## The layout

| Disk | by-path | Pool | Holds |
| --- | --- | --- | --- |
| SSD BIWIN 476.9 GB | `pci-0000:00:17.0-ata-2.0` | `rpool` | The system, k3s and the volumes of the `ssd` and `ssd-db` classes |
| HDD Toshiba MQ04UBB400 4 TB, USB 3 | `pci-0000:00:14.0-usb-0:2:1.0-scsi-0:0:0:0` on 14 December 2026 | `media` | The volumes of the `hdd` class: the media library |
| HDD ST320LM001 320 GB | `pci-0000:00:17.0-ata-1.0` | `tank` | The syncoid replicas, from phase 5 on |

`hosts/saradomin/zfs-disk.nix` declares the SSD alone: a 1 GiB ESP, 8 GiB
of swap and `rpool` on the rest, with `ashift=12`, `compression=lz4`,
`atime=off`, `xattr=sa`, `acltype=posixacl` and `mountpoint=none`. The
`media` and `tank` pools are created by hand, once, by the commands below. A
reinstall runs the Disko script, which then never formats the HDDs.

| Dataset | Mount point | Notes |
| --- | --- | --- |
| `rpool/root` | `/` | Daily snapshots |
| `rpool/nix` | `/nix` | |
| `rpool/var` | `/var/lib` | Daily snapshots |
| `rpool/log` | `/var/log` | |
| `rpool/rancher/server` | `/var/lib/rancher/k3s/server` | The k3s datastore and CA, daily snapshots |
| `rpool/rancher/agent` | `/var/lib/rancher/k3s/agent` | Container images |
| `rpool/k8s` | none | `quota=200G`, parent of the OpenEBS volumes, recursive daily snapshots |
| `rpool/reserved` | none | `refreservation=30G`; nothing writes to it |

The mounted datasets use `mountpoint=legacy`, so NixOS mounts them through
`fileSystems` and orders `/var/lib` before `/var/lib/rancher/k3s/...`.
Sanoid takes a snapshot of the datasets above once a day and keeps seven.

The `zfs` feature (`modules/features/system/zfs/`) sets the rest:

- The host ID is `c9f0eb3c`, the first 8 hex characters of saradomin's
  `/etc/machine-id`. ZFS records it in every pool, and phase 3 keeps the
  machine ID.
- The ARC takes at most 3 GiB of the 16 GiB, and the k3s pods the rest.
- ZFS scrubs every pool monthly and trims weekly. smartd watches every disk.
- The `media` pool is imported after the boot pools are mounted, and nothing
  waits for it. Without the USB disk, `zfs-import-media.service` tries for
  about a minute and fails alone; saradomin boots and k3s starts. Only the
  pods with a volume on `media` stay pending.
- Saradomin never forces an import. A pool last imported under another host
  ID needs `zpool import -f`, once, by hand.

Until phase 3, two outputs exist. `saradomin` keeps the installed ext4
layout, and `saradomin-zfs` is saradomin on the ZFS layout, with zram as its
main swap. Each refuses to activate over the other's root filesystem.

### Rehearse the layout in a VM

On zaros, boot `saradomin-zfs` in QEMU without a network beyond the host:

```sh
TMPDIR=/data/vm \
  nix run .#nixosConfigurations.saradomin-zfs.config.system.build.vmWithDisko
ssh -p 2223 felipe@localhost
```

The VM has no media disk, so `zfs-import-media.service` fails there, as it
does on saradomin without the USB disk. smartd fails too: QEMU's disks have
no SMART. Disko's VM forces the import of every pool, unlike saradomin.

`nixos-anywhere --vm-test` cannot rehearse this layout: its test disks have a
fixed size of 4 GiB, too small for the swap and the reservation.

## Phase 1: ZFS on the running system

### 1.1 Boot the transition system

The `saradomin` output on the ext4 layout loads ZFS, imports `media` when it
exists and runs smartd. Its kernel may differ from the running one, and only
the new kernel has the ZFS module, so boot into it rather than switch. On
saradomin, from an up-to-date checkout of `main`, note the units that fail
already, then boot:

```sh
systemctl --failed --no-pager
make boot HOST=saradomin
sudo reboot
```

The reboot also proves that saradomin boots without the `media` pool, which
does not exist yet. Once saradomin is back, check it:

```sh
hostid
cat /sys/module/zfs/parameters/zfs_arc_max
systemctl --failed
journalctl -b -u zfs-import-media.service --no-pager | tail -n 3
systemctl is-active k3s.service
```

Go on only if all of these are true:

- `hostid` prints `c9f0eb3c`.
- `zfs_arc_max` is `3221225472`.
- `systemctl --failed` lists `zfs-import-media.service` and nothing that it
  did not list before the reboot.
- The journal ends with `cannot import 'media': no such pool available`.
- k3s is `active`.

To go back, select the previous generation in the boot menu, or run
`make rollback HOST=saradomin` and reboot.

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
`recordsize=1M` on its volumes.

```sh
: "${disk:?}" &&
  sudo wipefs --all "${disk}-part1" "$disk" &&
  sudo zpool create -o ashift=12 \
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
  zfs list -r -o name,mountpoint,refreservation,compression media
```

Go on only if the first block printed `MEDIA-OK`, the pool is `ONLINE` and
`zfs list` shows `media`, `media/k8s` and `media/reserved` with mount point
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
a nix-config pull request removes the `/data` directories of
`hosts/saradomin/storage.nix`.

## Phase 2: stage on the media pool

The reinstall erases the SSD. Before it, stage on `media` what the new system
needs. The staging is a dataset mounted at `/mnt/staging`:

```sh
sudo zfs create -o mountpoint=/mnt/staging media/staging
```

`zfs-import-media.service` mounts it again at every boot. Stage three things:

- `host/`: the host state that phase 3 copies into the new system, as a
  tree rooted at `/`.
- `postgres/`: a dump of the CNPG cluster. The gielinor pull request defines
  how to take it and how to restore it.
- `pvcs/`: the volumes of the `local-path` class, which k3s keeps in
  `/var/lib/rancher/k3s/storage`. The gielinor pull request defines how to
  stop the apps that write to them; copy them only once nothing does.

Copy the host state. `/var/lib/rancher/k3s/server/tls` holds the cluster CA,
and `/var/lib/rancher/k3s/server/token` the cluster token. With both, the new
k3s server keeps its CA, and existing kubeconfigs stay valid.

```sh
sudo rsync -aHAX --relative /var/lib/sops-age /etc/ssh/ssh_host_* /etc/machine-id \
  /var/lib/nixos /var/lib/tailscale \
  /var/lib/rancher/k3s/server/tls /var/lib/rancher/k3s/server/token \
  /mnt/staging/host/
```

Then copy the volumes, and check that the copy is complete. The check prints
nothing when it is:

```sh
sudo rsync -aHAX /var/lib/rancher/k3s/storage /mnt/staging/pvcs/ &&
  sudo rsync -aHAXn --itemize-changes /var/lib/rancher/k3s/storage /mnt/staging/pvcs/
```

Go on only if the dump is in `postgres/`, the check printed nothing, and
this lists every file:

```sh
host=/mnt/staging/host
sudo ls -l "$host/var/lib/sops-age/keys.txt" "$host"/etc/ssh/ssh_host_* "$host/etc/machine-id" \
  "$host/var/lib/nixos/uid-map" "$host/var/lib/nixos/gid-map" \
  "$host/var/lib/rancher/k3s/server/token" "$host/var/lib/rancher/k3s/server/tls/server-ca.crt"
sudo ls -d "$host/var/lib/tailscale"
```

Also check that the SOPS age key, whose public key is `&main` in
`.sops.yaml`, has a copy off saradomin, for example on the macbook or in
Bitwarden. It is the only key that decrypts this repository's secrets.

## Phase 3: reinstall the SSD

nixos-anywhere, run from zaros, boots saradomin into a NixOS installer in RAM
with kexec, runs the Disko script of `saradomin-zfs` on the SSD, installs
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
  --flake .#saradomin-zfs --target-host felipe@saradomin \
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

The Disko script erases only `pci-0000:00:17.0-ata-2.0`. The `disko` phase
first destroys what is on that disk, then creates and mounts the layout. The
`reboot` phase exports `rpool`; without that export, the new system, which
never forces an import, does not import `rpool` that the installer imported
last.

```sh
extra=/run/user/$(id -u)/fel159-extra
nix run --inputs-from . nixpkgs#nixos-anywhere -- \
  --flake .#saradomin-zfs --target-host root@saradomin \
  --extra-files "$extra" --phases disko,install,reboot
```

If it stops before the `disko` phase, nothing is erased: power-cycle
saradomin. If it stops after it, the old system is gone. Run the same command
again with all phases from step 3.2, or reinstall the ext4 layout with
`--flake .#saradomin` and restore it from `/mnt/staging`. The installer ISO
of `docs/installer.md` is the fallback when kexec fails.

If the first boot stops in the initrd because it cannot import `rpool`, add
`zfs_force=1` to the kernel command line in the boot menu, once.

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
  "$host/var/lib/rancher/k3s/server/token" "$host/var/lib/rancher/k3s/server/tls/server-ca.crt"; do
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

Until a nix-config pull request makes the ZFS layout `saradomin`'s own, as
zaros did for Btrfs, activate `saradomin-zfs`.
`make switch HOST=saradomin` refuses, because its layout mounts `/` as ext4:

```sh
make switch HOST=saradomin-zfs DANGEROUS_ALLOW_LOCAL_CROSS_HOST=1
```

### 4.2 Bring the cluster back

k3s starts with the staged CA and token and an empty datastore. A kubeconfig
from before the reinstall still connects. The gielinor pull request brings the
apps back: OpenEBS and its classes first, then each app with its volumes from
`/mnt/staging/pvcs` in the new classes, one app at a time, and the CNPG
cluster restored from `/mnt/staging/postgres`.

## Phase 5: the replica pool and cleanup

### 5.1 Check the 320 GB HDD

Run its long SMART self-test first; it takes a few hours:

```sh
disk=/dev/disk/by-path/pci-0000:00:17.0-ata-1.0
sudo smartctl -t long "$disk"
sudo smartctl -l selftest -H -A "$disk"
```

Go on only if the self-test completed without error, the health is `PASSED`
and `Reallocated_Sector_Ct` and `Current_Pending_Sector` are 0. The disk held
the NTFS partitions of an old Windows install on 14 December 2026; check with
`lsblk` that it holds nothing to keep.

### 5.2 Create the tank pool

```sh
: "${disk:?}" &&
  sudo wipefs --all "$disk"-part* "$disk" &&
  sudo zpool create -o ashift=12 \
    -O compression=lz4 -O atime=off -O xattr=sa -O acltype=posixacl -O mountpoint=none \
    tank "$disk" &&
  echo TANK-OK
```

Then a nix-config pull request adds `tank` to `my.zfs.extraPools` and the
syncoid replication of the snapshotted datasets to `tank`. Once the first
replica exists, restore one volume from a snapshot as a test.

### 5.3 Delete the staging

The staging holds the SOPS age key and the SSH host keys. Delete it once the
apps run from their new volumes and the CNPG cluster is restored:

```sh
sudo zfs destroy -r media/staging
```
