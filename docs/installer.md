# Installer ISO

`nix build .#installer-iso` builds a minimal NixOS installer from
`hosts/installer`. It has flakes enabled, Disko, git, rsync and ZFS. Its sshd
starts on boot and accepts the keys in `my.infrastructure.ssh.authorizedKeys`
for root, so the install can run over SSH.

## Zaros's disks

Zaros has two NVMe disks. The system disk, a 1 TB KINGSTON SNV2S1000G at
`pci-0000:10:00.0-nvme-1`, is DRAM-less QLC and stalls under sustained writes.
It keeps only `/`, `/nix` and `/home`. The data disk, a 2 TB KINGSTON
SNV3S2000G at `pci-0000:02:00.0-nvme-1`, takes every heavy write. Two steps
move zaros to that layout, and each has its own output. Everything on the
data disk lives under `/data`, except `~/repos` and `~/.cache`.

| Output | System disk | Data disk | Applied by |
| --- | --- | --- | --- |
| `zaros` | installed ext4 | installed ext4 at `/mnt/games`, `hosts/zaros/data-disk-ext4.nix` | today |
| `zaros-data-btrfs` | installed ext4 | Btrfs, `hosts/zaros/data-disk.nix` | step 1, `switch` |
| `zaros-btrfs` | Btrfs, `hosts/zaros/disk.nix` | Btrfs, as in step 1 | step 2, reinstall |

`hosts/zaros/data-disk.nix` declares the data disk's areas without naming a
service. The Btrfs filesystem has the label `data`. Every area is a
subvolume with `compress=zstd:1`, `noatime` and `nofail`, so zaros boots
without the disk:

| Subvolume | Mount point | Holds |
| --- | --- | --- |
| `@games` | `/data/games` | The Steam library, Hydra, the ROMs and the recomps |
| `@repos` | `~/repos` | Repositories, with Snapper: 12 hourly and 3 daily snapshots |
| `@repos-snapshots` | `~/repos/.snapshots` | Those snapshots |
| `@cache` | `~/.cache` | Caches, with the Go module, npm and pnpm stores |
| `@work` | `/data/work` | Orca's worktrees in `/data/work/orca`, bound to `~/orca/workspaces` |
| `@containers` | `/data/containers` | Docker's data root, `/data/containers/docker` |
| `@nix-build` | `/data/nix-build` | The nix-daemon's build directory |
| `@vm` | `/data/vm` | VM disk images, No_COW |
| `@models` | `/data/models` | Local AI models, Ollama's in `/data/models/ollama` |
| `@scratch` | `/data/scratch` | Heavy jobs' work files, evidence and the step 2 staging |

`hosts/zaros/storage.nix` points each service at its area. Docker, the
nix-daemon and Ollama start only when their area is mounted
(`RequiresMountsFor`), so a missing data disk never fills the system disk.
The Docker and nix-daemon sockets wait for it too. Without the disk, zaros
boots 10 seconds later, when the device times out, and `docker` and `nix`
fail at once. The Home Manager activation fails as well, and the files of
the last activation stay in place.
New files in the Docker volumes, where the Postgres of mapa-do-acerto and
the MongoDB of LunaGC run, and in `/data/vm` inherit No_COW from their
directory.

The Docker data root moves from `/var/lib/docker` to an area of its own.
Docker runs its own containerd, whose state lives in the data root, so
`/var/lib/containerd` does not exist and gets no area.

## Step 1: the data disk

Step 1 copies the data disk to the 4 TB external disk (ext4, label `hd4tb`),
formats the data disk with the layout of `hosts/zaros/data-disk.nix`, fills
its areas and activates `zaros-data-btrfs`. The system disk keeps every file
it holds until step 1.8, so step 1.7 can go back to `zaros`. Run step 1 on a
text console with the graphical session logged out.

### 1.1 Decide what stays

The copy to the external disk is the slowest part, and it scales with what
stays on the data disk. Uninstall in Steam the games you do not want to keep.
Then measure what is left and what the system disk moves to the data disk:

```sh
sudo du -xsh /mnt/games/* /mnt/games/SteamLibrary/steamapps/common/* | sort -rh
sudo du -xsh --exclude=nix-build --exclude=zaros-scratch /mnt/games
sudo du -xsh /var/lib/docker ~/repos ~/orca/workspaces ~/.cache
```

On 12 December 2026 the data disk held 1.2 TB: 1.1 TB of Steam games, of
which the 8 largest took 787 GB, and 100 GB of other directories. The system
disk moves about 230 GB: Docker 95 GB, `~/.cache` 104 GB, `~/repos` 17 GB and
the worktrees 5 GB. `go clean -cache` empties the 71 GB of `~/.cache/go-build`
before the copy. Ollama's models stay behind: Ollama downloads them again into
`/data/models/ollama`.

Go on only if the first sum fits on the external disk and both sums together
leave at least 200 GB free on the 1.8 TB data disk, for the staging of step 2.

### 1.2 Build on the running host

Build the system and the format script of the data disk while the network
and the old layout work. Run this from a checkout of this repository. The
paths go to the system disk, because step 1.6 moves `~/repos`.

```sh
mkdir -p ~/fel64-step1
nix build --no-link --print-out-paths \
  .#nixosConfigurations.zaros-data-btrfs.config.system.build.toplevel > ~/fel64-step1/toplevel
nix build --no-link --print-out-paths \
  .#nixosConfigurations.zaros-data-btrfs.config.system.build.formatScript > ~/fel64-step1/format
```

### 1.3 Copy the data disk to the external disk

```sh
sudo mkdir -p /media/hd4tb
sudo mount LABEL=hd4tb /media/hd4tb
df -h /media/hd4tb
sudo rsync -aHAXx --info=progress2 --exclude=/nix-build/ --exclude=/zaros-scratch/ \
  --exclude=/lost+found/ /mnt/games/ /media/hd4tb/games/
sudo rsync -aHAXxn --itemize-changes --exclude=/nix-build/ --exclude=/zaros-scratch/ \
  --exclude=/lost+found/ /mnt/games/ /media/hd4tb/games/ | head
```

Go on only if the last command prints nothing. It lists every file that the
copy is still missing.

### 1.4 Stop what writes to the moving data

Log out of the graphical session and log in on a text console with
Ctrl+Alt+F3. Stop Docker and every user service, then list your processes:

```sh
sudo systemctl stop docker.socket docker.service
systemctl --user stop claude-remote-control.service
ps -u "$USER" -o pid,comm
sudo fuser -vm /mnt/games
```

Go on only if `ps` lists nothing but the console's shell and the user
manager, and `fuser` lists no process.

### 1.5 Erase and format the data disk

```sh
nv3=/dev/disk/by-path/pci-0000:02:00.0-nvme-1
sudo umount /mnt/games
lsblk -o NAME,MODEL,SIZE,FSTYPE,MOUNTPOINTS "$nv3"
```

Go on only if `lsblk` shows the KINGSTON SNV3S2000G of 1.8 TB with no mount
point. Then erase it and create the layout:

```sh
sudo wipefs -a "$nv3"-part* && sudo wipefs -a "$nv3" &&
  sudo "$(cat ~/fel64-step1/format)" && echo FORMAT-OK
```

The format script makes the partition, the filesystem and the subvolumes.
It erases nothing: the Disko script of step 2 runs the same code on this
disk, which then holds the staging. The `wipefs` lines erase the old ext4.

### 1.6 Fill the areas

Mount the filesystem's top level and copy each area into its subvolume. Set
No_COW on the volumes and VM directories first: a file inherits it only when
it is created.

```sh
top=/run/data-disk
sudo mkdir -p "$top"
sudo mount -o subvol=/,compress=zstd:1,noatime /dev/disk/by-partlabel/disk-storage-data "$top"
sudo mkdir -p "$top/@containers/docker/volumes" "$top/@work/orca" "$top/@scratch/evidence"
sudo chattr +C "$top/@containers/docker/volumes" "$top/@vm"
sudo rsync -aHAX --info=progress2 --exclude=/nix-config-evidence/ \
  /media/hd4tb/games/ "$top/@games/"
sudo rsync -aHAX /media/hd4tb/games/nix-config-evidence/ "$top/@scratch/evidence/"
sudo rsync -aHAXx /var/lib/docker/ "$top/@containers/docker/"
sudo rsync -aHAXx ~/repos/ "$top/@repos/"
sudo rsync -aHAXx ~/orca/workspaces/ "$top/@work/orca/"
sudo rsync -aHAXx ~/.cache/ "$top/@cache/"
sudo lsattr -d "$top/@containers/docker/volumes"/*/_data "$top/@vm"
sudo umount "$top"
```

Go on only if every `rsync` exits without an error and every line of
`lsattr` has a `C`.

Keep the old copies on the system disk under other names, so the mounts of
step 1.7 do not hide them:

```sh
mv ~/repos ~/repos.nv2 && mv ~/orca/workspaces ~/orca/workspaces.nv2 &&
  mv ~/.cache ~/.cache.nv2 && mkdir ~/repos ~/orca/workspaces ~/.cache
```

### 1.7 Switch

```sh
system=$(cat ~/fel64-step1/toplevel)
sudo nix-env -p /nix/var/nix/profiles/system --set "$system" &&
  sudo "$system/bin/switch-to-configuration" switch && echo SWITCH-OK
```

The switch refuses to start when the data disk is not Btrfs. Then check the
areas and the services:

```sh
findmnt -t btrfs -o TARGET,FSROOT,OPTIONS
findmnt ~/orca/workspaces
systemctl is-active docker nix-daemon ollama
docker info -f '{{.DockerRootDir}}'
sudo lsattr -d /data/containers/docker/volumes/*/_data /data/vm
```

The games moved from `/mnt/games` to `/data/games`, so the applications that
keep a path there need it changed by hand. This repository sets none of
these paths. Log in to the graphical session and change them:

- Steam: in Settings > Storage, add the library `/data/games/SteamLibrary`
  and remove the one in `/mnt/games`. Then start one game.
- Hydra Launcher: set the download folder to `/data/games/hydra/downloads`.
- Cemu: in the game paths, replace `/mnt/games` with `/data/games`.
- Longshot: open the Ocarina of Time ROM again from `/data/games/roms`.
- qBittorrent: save new downloads in `/data/games/Downloads`.

`/data/games/recomps` replaces `/mnt/games/recomps` for RecompLauncher's
games. Then run `task up` in mapa-do-acerto and open an Orca worktree.

To go back, switch to the previous system, which mounts the data disk by the
old ext4 UUID and finds nothing there. Then restore the old names and the
ext4 data disk from the external disk:

```sh
sudo nix-env -p /nix/var/nix/profiles/system --rollback &&
  sudo /nix/var/nix/profiles/system/bin/switch-to-configuration switch
rmdir ~/repos ~/orca/workspaces ~/.cache &&
  mv ~/repos.nv2 ~/repos && mv ~/orca/workspaces.nv2 ~/orca/workspaces && mv ~/.cache.nv2 ~/.cache
nv3=/dev/disk/by-path/pci-0000:02:00.0-nvme-1
sudo wipefs -a "$nv3"-part* && sudo wipefs -a "$nv3" &&
  echo 'type=linux' | sudo sfdisk --label gpt "$nv3" && sudo udevadm settle &&
  sudo mkfs.ext4 -U 8701a071-fed6-475b-a14c-40ef8e46e76a "$nv3"-part1 &&
  sudo mount /mnt/games && sudo rsync -aHAX /media/hd4tb/games/ /mnt/games/ &&
  sudo systemd-tmpfiles --create && echo BACK-OK
```

Before step 1.5, going back takes only `sudo mount /mnt/games`. Before the
switch of step 1.7, skip the first command.

### 1.8 Delete the old copies

After a few days on `zaros-data-btrfs`, delete what the system disk still
holds of the moved data, and the stores that the caches replaced:

```sh
rm -rf ~/repos.nv2 ~/orca/workspaces.nv2 ~/.cache.nv2 ~/.npm ~/.local/share/pnpm/store
chmod -R u+w ~/go/pkg/mod && rm -rf ~/go/pkg/mod
sudo rm -rf /var/lib/docker /var/lib/ollama/models
df -h /
```

Keep the copy on the external disk until step 2 is over. Then make the step
permanent in this repository: `zaros` imports `hosts/zaros/data-disk.nix` and
`hosts/zaros/storage.nix`, `hosts/zaros/data-disk-ext4.nix` and the
`zaros-data-btrfs` output go, and the heavy jobs of `AGENTS.md` move to
`/data/scratch` and `/data/vm`.

## Step 2: reinstall without network

The installer needs no network when it gets everything already built. Build
the host's Disko script and system on the running host, and copy both into a
binary cache on a disk the reinstall keeps. The installer then evaluates
nothing. `disko --flake` and `nixos-install --flake` evaluate the flake, and
they fetch its inputs from the network.

The steps below reinstall Zaros on its Btrfs layout, after step 1. The
staging directory is `/data/scratch/migration` on the data disk, whose
contents the reinstall keeps. Step 2.1 creates it, stages what the first boot
needs and the data that the reinstall keeps, and copies the staging to the
external disk. Step 2.3 restores the staging before the first boot, so no
service starts on empty state.

### 2.1 Stage on the running host

Copy the host state that the first boot needs: the SOPS age key, the UID and
GID allocations in `/var/lib/nixos`, the SSH host keys and the machine ID.
Copy the data that the reinstall keeps: `/home` and the Tailscale, Bluetooth,
libvirt and NetworkManager state. `rsync -x` stays on the system disk, so it
leaves out `~/repos`, `~/.cache` and the worktrees, which live on the data
disk. Then build the Disko script and the system, copy both into a binary
cache and check the cache. Run these commands from a checkout of this
repository.

```sh
staging=/data/scratch/migration
mkdir -p "$staging"
sudo rsync -aHAX --relative /var/lib/sops-age /var/lib/nixos /etc/ssh/ssh_host_* \
  /etc/machine-id "$staging/host/"
sudo rsync -aHAXx /home "$staging/data/"
sudo rsync -aHAX --relative /var/lib/tailscale /var/lib/bluetooth /var/lib/libvirt \
  /etc/NetworkManager/system-connections "$staging/data/"
nix build --no-link --print-out-paths \
  .#nixosConfigurations.zaros-btrfs.config.system.build.diskoScript > "$staging/disko"
nix build --no-link --print-out-paths \
  .#nixosConfigurations.zaros-btrfs.config.system.build.toplevel > "$staging/toplevel"
systemd-run --user --scope --quiet -p MemorySwapMax=0 -p MemoryHigh=4G -- \
  nix copy --to "file://$staging/cache?compression=zstd" \
  "$(cat "$staging/disko")" "$(cat "$staging/toplevel")"
nix store verify --store "file://$staging/cache" --no-trust --recursive \
  "$(cat "$staging/disko")" "$(cat "$staging/toplevel")" && echo CACHE-OK
```

Run these commands in a plain shell on the host. The agent sandbox of Orca
is a `buildFHSEnv` that mounts a tmpfs with `ld.so.cache` and `ld.so.conf`
links over glibc's `etc/`. Nix inside it reads the store through that view.
There, `nix copy` writes the changed glibc into the cache, and
`nix store verify` reports glibc as modified although the store is intact
(FEL-148). From an agent, run each Nix command in the host namespace with
`systemd-run --user --pipe --wait --quiet --same-dir -- <command>`. Without
`--same-dir`, the command runs in the home directory, where `nix build` finds
no flake.

`MemoryHigh=4G` holds the page cache of the copy to 4 GB. Without it, a
rehearsal job that ran this copy and `mkfs` reached 15.5 GB of page cache and
evicted the rest of the desktop's. `MemorySwapMax=0` keeps the cap from
pushing the copy's own memory into swap. `--scope` keeps the copy in the calling
shell's namespaces, so it does not replace the host-namespace run above.

Go on only if the last command prints `CACHE-OK`. When an entry of the cache
is damaged, `nix store verify` exits non-zero. It names the path when the NAR
content does not match the path's hash. When a NAR file does not decompress,
it stops with `failed to read compressed data` and names no path. This loop
names every path whose NAR file does not match the `FileHash` line of its
`.narinfo` file:

```sh
staging=/data/scratch/migration
for narinfo in "$staging"/cache/*.narinfo; do
  nar=$staging/cache/$(sed -n 's/^URL: //p' "$narinfo")
  [ "sha256:$(nix-hash --type sha256 --flat --base32 "$nar")" = "$(sed -n 's/^FileHash: //p' "$narinfo")" ] ||
    sed -n 's/^StorePath: //p' "$narinfo"
done
```

Repair each path that `nix store verify` or the loop names. Check the path in
the store with `nix-store --verify-path`, in the host namespace. Repair it
with `sudo nix-store --repair-path` only when that check fails too. Then
delete the path's entry from the cache and copy it again. The entry is the
`.narinfo` file and the NAR file that its `URL` line names. `nix copy` skips
every path that the cache already lists, and it keeps a NAR file that already
exists. A NAR file is named after the hash of its compressed content. When the
file is damaged after `nix copy` wrote it, a new copy has the same name, so a
copy that deletes only the `.narinfo` file keeps the damaged NAR. These blocks
run in bash and in zsh.

```sh
staging=/data/scratch/migration
bad=/nix/store/<hash>-<name>   # as nix store verify or the loop names it
nix-store --verify-path "$bad" || sudo nix-store --repair-path "$bad"
narinfo=$staging/cache/$(basename "$bad" | cut -d- -f1).narinfo
rm "$staging/cache/$(sed -n 's/^URL: //p' "$narinfo")" "$narinfo"
nix copy --to "file://$staging/cache?compression=zstd" "$bad"
```

Run the `nix store verify` command of step 2.1 again, and go on only when it
prints `CACHE-OK`.

Then copy the staging to the external disk. If the data disk fails in the
installer, step 2.2 reads the same files from there.

```sh
sudo mkdir -p /media/hd4tb
sudo mount LABEL=hd4tb /media/hd4tb
sudo rsync -aHAX /data/scratch/migration/ /media/hd4tb/migration/ && echo COPY-OK
sudo umount /media/hd4tb
```

### 2.2 Check the disks in the installer

Boot the installer in UEFI mode. Nothing is erased in this step, and a reboot
returns to the old system. Mount the staging subvolume at `/staging`, outside
`/mnt`, because the Disko script unmounts everything under `/mnt` first. If
the data disk does not mount, mount the external disk there instead, with
`mount -o ro LABEL=hd4tb /staging`: it holds the same `migration` directory.
Run steps 2.2 and 2.3 in one shell, because step 2.3 uses the variables that
step 2.2 sets.

```sh
mkdir -p /staging
mount -o ro,subvol=@scratch /dev/disk/by-partlabel/disk-storage-data /staging
system=$(cat /staging/migration/toplevel)
disko=$(cat /staging/migration/disko)
nix store verify --store file:///staging/migration/cache --no-trust --recursive "$disko" "$system" &&
  echo CACHE-OK
nix copy --no-check-sigs --from file:///staging/migration/cache "$disko"
# The disks that the Disko script erases:
grep -m1 '^for dev in' "$(readlink -f "$disko")"
ls -l /dev/disk/by-path/
lsblk -o NAME,MODEL,SIZE,MOUNTPOINTS
# The host state and the data that step 2.3 restores, and the boot mode:
host=/staging/migration/host
data=/staging/migration/data
ls -l "$host/var/lib/sops-age/keys.txt" "$host"/etc/ssh/ssh_host_* "$host/etc/machine-id" \
  "$host/var/lib/nixos/uid-map" "$host/var/lib/nixos/gid-map"
ls -d "$data/home/felipe" "$data/var/lib/tailscale" \
  "$data/var/lib/bluetooth" "$data/var/lib/libvirt" "$data/etc/NetworkManager/system-connections"
ls -d /sys/firmware/efi
```

Go on only if all of these are true:

- `nix store verify` printed `CACHE-OK`. Otherwise reboot into the old system
  and repair the cache as step 2.1 describes.
- The `for dev in` line names one disk, the system disk:
  `pci-0000:10:00.0-nvme-1`, the KINGSTON SNV2S1000G of 931.5 GiB. The script
  also formats and mounts the data disk, but it skips a disk that already has
  its partition, filesystem and subvolumes, and erases nothing there.
- The disk mounted at `/staging` is another disk.
- The first `ls` listed every file, and `keys.txt` is not empty.
- The second `ls` listed every directory. The Disko script erases `/home` and
  the other state on the system disk.
- `/sys/firmware/efi` exists. The installer then runs in UEFI mode, which
  systemd-boot needs to write its boot entry into the EFI variables.

### 2.3 Erase and install

Restore the top-level trees of `host` and `data`, not the two directories
themselves. `rsync` would otherwise give the root of the new system the owner
and mode of `host` or `data`.

Restore each Btrfs subvolume with its own `rsync`: `@root` and `@home`.
Btrfs refuses a hard link between two subvolumes, and one `rsync -H` over both
would skip such files and exit with code 23.

The block stops at the first command that fails, and prints `INSTALL-OK` only
when every command succeeded. It stops before the Disko script when `host`,
`data`, `disko` or `system` is empty, for example in a new shell after the SSH
session dropped, and every later line stops on an empty variable too. Run
step 2.2 again in that shell first.

```sh
# Erases the system disk without asking, then mounts the new layout on /mnt.
: "${host:?}" "${data:?}" "${disko:?}" "${system:?}" &&
  "${disko:?}" &&
  rsync -aHAX "${host:?}/etc" "${host:?}/var" /mnt/ &&
  rsync -aHAX "${data:?}/etc" "${data:?}/var" /mnt/ &&
  rsync -aHAX "${data:?}/home" /mnt/ &&
  nix copy --no-check-sigs --from file:///staging/migration/cache --to /mnt "${system:?}" &&
  nixos-install --system "${system:?}" --no-root-passwd --no-channel-copy &&
  umount -R /mnt &&
  echo INSTALL-OK
```

Reboot without the installer only after the block prints `INSTALL-OK`. If it
stops earlier, boot the installer again and repeat from step 2.2. Keep
`/data/scratch/migration/data` until step 5 of the FEL-93 runbook passes.

To go back before the block runs, reboot into the old system. After the
Disko script, the old system disk is gone: run step 2.3 again, from the
external disk's copy if the data disk's staging is damaged.

### 2.4 Delete the staged host state

The staged host state holds the SOPS age key, which decrypts every secret of
this repository, and the SSH host keys. Delete it on both disks once the new
system runs with them. Check first that the secrets are decrypted and that the system has
the staged keys:

```sh
staging=/data/scratch/migration
sudo ls /run/secrets
for f in "$staging/host/var/lib/sops-age/keys.txt" "$staging"/host/etc/ssh/ssh_host_*; do
  sudo cmp "$f" "/${f#"$staging/host/"}"
done
```

Go on only if `ls` lists the secrets and `cmp` prints nothing.

```sh
sudo rm -r "${staging:?}/host"
sudo mount LABEL=hd4tb /media/hd4tb && sudo rm -r /media/hd4tb/migration/host &&
  sudo umount /media/hd4tb
```

The cache, `disko` and `toplevel` hold no secrets. Delete them when you no
longer want to reinstall from them:

```sh
rm -r /data/scratch/migration/cache /data/scratch/migration/disko /data/scratch/migration/toplevel
```
