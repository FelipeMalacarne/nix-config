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
moved zaros to that layout on 13 December 2026: step 1 moved the data disk,
and step 2 reinstalled the system disk. Step 2 also serves any later
reinstall of the system disk. Everything on the data disk lives under `/data`,
except `~/repos` and `~/.cache`.

| Disk | Layout | File |
| --- | --- | --- |
| System | ESP, swap and Btrfs: `@root`, `@home`, `@home-snapshots`, `@nix` | `hosts/zaros/system-disk.nix` |
| Data | Btrfs, one subvolume per area | `hosts/zaros/data-disk.nix` |

Each layout refuses to activate while its disk holds another filesystem.
`hosts/zaros/vm.nix` boots both layouts in QEMU.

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
| `@videos` | `~/Videos` | Recordings, outside the `/home` snapshots |
| `@work` | `/data/work` | Orca's worktrees in `/data/work/orca`, bound to `~/orca/workspaces` |
| `@containers` | `/data/containers` | Docker's data root, `/data/containers/docker` |
| `@nix-build` | `/data/nix-build` | The nix-daemon's build directory |
| `@vm` | `/data/vm` | VM disk images, No_COW |
| `@models` | `/data/models` | Local AI models, Ollama's in `/data/models/ollama` |
| `@scratch` | `/data/scratch` | Heavy jobs' work files, evidence and the step 2 staging |

`hosts/zaros/data-disk-services.nix` points each service at its area.
Docker, the nix-daemon and Ollama start only when their area is mounted
(`RequiresMountsFor`), so a missing data disk never fills the system disk.
The Docker and nix-daemon sockets wait for it too. Without the disk, zaros
boots 10 seconds later, when the device times out, and `docker` and `nix`
fail at once. The Home Manager activation fails as well, and the files of
the last activation stay in place.
New files in the Docker volumes, where the Postgres of mapa-do-acerto and
the MongoDB of LunaGC run, and in `/data/vm` inherit No_COW from their
directory.

systemd-tmpfiles runs before the data disk's mounts: at boot it races them,
since they are `nofail`, and a switch mounts new filesystems after it. So the
units that need the mounts apply their tmpfiles rules again once the mounts
are there. `data-disk-areas.service` sets the owners and attributes of the
areas, `ollama-models.service` creates Ollama's models directory, and Docker
sets No_COW on its volumes before it starts.

The Docker data root moves from `/var/lib/docker` to an area of its own.
Docker runs its own containerd, whose state lives in the data root, so
`/var/lib/containerd` does not exist and gets no area.

## Step 1: the data disk

Step 1 copies the data disk to the 4 TB external disk (ext4, label `hd4tb`),
formats the data disk with the layout of `hosts/zaros/data-disk.nix`, fills
its areas and activates it. The system disk keeps every file it holds until
step 1.9, so step 1.7 can go back to the ext4 data disk.

Steps 1.1 to 1.7 ran on 13 December 2026, with `zaros-data-btrfs`, the output
that step 1.8 merged into `zaros`. Steps 1.4 to 1.7 ran from the graphical
session with Orca's workers paused, and zaros rebooted right after the switch.

### 1.1 Decide what stays

The copy to the external disk is the slowest part, and it scales with what
stays on the data disk. Uninstall in Steam the games you do not want to keep.
Then measure what is left and what the system disk moves to the data disk:

```sh
sudo du -xsh /mnt/games/* /mnt/games/SteamLibrary/steamapps/common/* | sort -rh
sudo du -xsh --exclude=nix-build --exclude=zaros-scratch /mnt/games
sudo du -xsh /var/lib/docker ~/repos ~/orca/workspaces ~/.cache
```

On the morning of 12 December 2026 the data disk held 1.2 TB, 1.1 TB of it
Steam games; by the afternoon, after uninstalls, it held 486 GB. The system
disk moves about 230 GB: Docker 95 GB, `~/.cache` 104 GB, `~/repos` 17 GB and
the worktrees 5 GB. `go clean -cache` empties the 71 GB of `~/.cache/go-build`
before the copy. Ollama's models stay behind: Ollama downloads them again into
`/data/models/ollama`.

Go on only if the first sum fits on the external disk and both sums together
leave at least 200 GB free on the 1.8 TB data disk, for the staging of step 2.

### 1.2 Build on the running host

Build the system and the format script of the data disk while the network
and the old layout work, and `fuser` and `lsof`, which zaros does not
install. Run this
from a checkout of this repository. The links go to the system disk, because
step 1.6 moves `~/repos`, and they keep the builds from the weekly garbage
collection until step 1.9.

```sh
mkdir -p ~/fel64-step1
nix build --out-link ~/fel64-step1/toplevel \
  .#nixosConfigurations.zaros.config.system.build.toplevel
nix build --out-link ~/fel64-step1/format \
  .#nixosConfigurations.zaros.config.system.build.formatScript
nix build --out-link ~/fel64-step1/psmisc --inputs-from . nixpkgs#psmisc
nix build --out-link ~/fel64-step1/lsof --inputs-from . nixpkgs#lsof
```

### 1.3 Copy the data disk to the external disk

Copy it while you still use the session. Step 1.4 copies what changes in the
meantime.

```sh
sudo mkdir -p /media/hd4tb
sudo mount LABEL=hd4tb /media/hd4tb
df -h /media/hd4tb
sudo rsync -aHAXx --info=progress2 --exclude=/nix-build/ --exclude=/zaros-scratch/ \
  --exclude=/lost+found/ /mnt/games/ /media/hd4tb/games/
```

The copy leaves out `/mnt/games/nix-build` and `/mnt/games/zaros-scratch`,
the Nix build directory and the heavy jobs' work files, which step 1.5
erases. Move anything you want to keep out of `zaros-scratch` first.

### 1.4 Stop what writes, then finish the copy

From here to the reboot of step 1.7, nothing may write to the data disk,
`~/repos` or `~/orca/workspaces`. The graphical session can stay open. Close
Steam, the games and every other program with files on `/mnt/games`, close
the editors and terminals that work in `~/repos` and `~/orca/workspaces`, and
pause Orca's workers and the other agents. Then stop Docker and the remote
control, and list what still uses the data disk, `~/repos` or the worktrees.
The block leaves `~/repos` first, so its own shell does not count:

```sh
cd ~
sudo systemctl stop docker.socket docker.service
systemctl --user stop claude-remote-control.service
sudo ~/fel64-step1/psmisc/bin/fuser -vm /mnt/games
sudo ~/fel64-step1/lsof/bin/lsof -w -n -P -Ki | grep -E " $HOME/(repos|orca/workspaces)(/| |$)"
```

Go on only if neither `fuser` nor `lsof` lists a process. `lsof` lists every
process with a file or its working directory there. If either lists a process
of the graphical session that you cannot close, log out of the session, log
in on a text console with Ctrl+Alt+F3 and run the block again.

Nothing writes to the data disk anymore, so copy what changed since step 1.3
and check the copy. The external disk then holds the only copy of what
cannot be downloaded again: the ROMs, the recomps and the pictures. Their
check compares content.

```sh
sudo rsync -aHAXx --exclude=/nix-build/ --exclude=/zaros-scratch/ --exclude=/lost+found/ \
    /mnt/games/ /media/hd4tb/games/ &&
  out=$(sudo rsync -aHAXxn --itemize-changes --exclude=/nix-build/ --exclude=/zaros-scratch/ \
    --exclude=/lost+found/ /mnt/games/ /media/hd4tb/games/) && [ -z "$out" ] &&
  out=$(sudo rsync -aHAXxnc --itemize-changes /mnt/games/roms /mnt/games/recomps \
    /mnt/games/Pictures /media/hd4tb/games/) && [ -z "$out" ] && echo COPY-OK
```

Go on only if it prints `COPY-OK`.

### 1.5 Erase and format the data disk

```sh
nv3=/dev/disk/by-path/pci-0000:02:00.0-nvme-1
sudo umount /mnt/games
lsblk -o NAME,MODEL,SIZE,FSTYPE,MOUNTPOINTS "$nv3"
```

Go on only if `lsblk` shows the KINGSTON SNV3S2000G of 1.8 TB with no mount
point. Then erase it and create the layout:

```sh
sudo wipefs -a "$nv3"-part[0-9]* && sudo wipefs -a "$nv3" &&
  sudo ~/fel64-step1/format && echo FORMAT-OK
```

`-part[0-9]*` names the partitions only. udev also makes a directory
`pci-0000:02:00.0-nvme-1-part`, and `wipefs` stops at a directory without
erasing anything. The `wipefs` lines erase the old ext4. The format script
makes the partition, the filesystem and the subvolumes. On a disk that
already has them, as in step 2, it erases nothing.

### 1.6 Fill the areas

Mount the filesystem's top level and copy each area into its subvolume. Set
No_COW on the volumes and VM directories first: a file inherits it only when
it is created.

```sh
top=/run/data-disk
sudo mkdir -p "$top"
sudo mount -o subvol=/,compress=zstd:1,noatime /dev/disk/by-partlabel/disk-storage-data "$top"
sudo mkdir -p "$top/@containers/docker/volumes" "$top/@work/orca" "$top/@scratch/evidence" &&
  sudo chattr +C "$top/@containers/docker/volumes" "$top/@vm" &&
  sudo rsync -aHAX --info=progress2 --exclude=/nix-config-evidence/ \
    /media/hd4tb/games/ "$top/@games/" &&
  sudo rsync -aHAX /media/hd4tb/games/nix-config-evidence/ "$top/@scratch/evidence/" &&
  sudo rsync -aHAXx /var/lib/docker/ "$top/@containers/docker/" &&
  sudo rsync -aHAXx ~/repos/ "$top/@repos/" &&
  sudo rsync -aHAXx ~/orca/workspaces/ "$top/@work/orca/" &&
  sudo rsync -aHAXx ~/.cache/ "$top/@cache/" && echo FILL-OK
sudo sh -c "lsattr -d $top/@containers/docker/volumes/*/_data $top/@vm"
sudo umount "$top"
```

Go on only if it prints `FILL-OK` and every line of `lsattr` has a `C`.
`sh -c` expands the glob as root: `@containers/docker` keeps the 0710 mode of
`/var/lib/docker`.

Keep the old copies on the system disk under other names, so the mounts of
step 1.7 do not hide them:

```sh
mv ~/repos ~/repos.nv2 && mv ~/orca/workspaces ~/orca/workspaces.nv2 &&
  mv ~/.cache ~/.cache.nv2 && mkdir ~/repos ~/orca/workspaces ~/.cache
```

### 1.7 Switch

The pre-switch checks run first, before the system profile changes. They
refuse when the data disk is not Btrfs. The block records the current
generation in `~/fel64-step1/previous` for going back.

```sh
system=$(readlink -f ~/fel64-step1/toplevel)
sudo "$system/bin/switch-to-configuration" check &&
  readlink /nix/var/nix/profiles/system | sed 's/^system-\([0-9]*\)-link$/\1/' > ~/fel64-step1/previous &&
  sudo nix-env -p /nix/var/nix/profiles/system --set "$system" &&
  { sudo "$system/bin/switch-to-configuration" switch; rc=$?; [ "$rc" = 0 ] || [ "$rc" = 4 ]; } &&
  sudo systemctl start docker.socket docker.service && echo "SWITCH-OK rc=$rc"
```

The switch exits with 4 when it has switched but some unit failed to start,
even an unrelated one. `systemctl --failed` lists them. The block goes on in
that case, and any other code stops it.

Reboot as soon as it prints `SWITCH-OK`. The switch mounts the areas over
the old directories, which needs no closed session, but the programs started
before it keep their open files and working directories on the system disk.
After the reboot, every program opens the areas.

The session keeps writing to `~/.cache` until the reboot, which a cache
tolerates. The copy of step 1.6 may hold files that the session was halfway
through writing, and programs rebuild such files. What it wrote after that
copy is lost: before the rename of step 1.6 it goes to `~/.cache.nv2`, and
after it to the system disk under the new mount point, hidden there until
step 2 erases that disk.

The switch mounts the new areas after systemd-tmpfiles has run, so
`data-disk-areas.service` and `ollama-models.service` set the areas' owners
and attributes once they are mounted, and Docker sets its own before it
starts. Step 1.4 stopped Docker, and a switch does not start a stopped unit,
hence the `systemctl start`. Then check the areas and the services:

```sh
findmnt -t btrfs -o TARGET,FSROOT,OPTIONS
findmnt ~/orca/workspaces
systemctl is-active docker nix-daemon.socket ollama data-disk-areas
ls -ld /data/scratch /data/vm ~/repos ~/.cache /data/models/ollama
docker info -f '{{.DockerRootDir}}'
sudo sh -c 'lsattr -d /data/containers/docker/volumes/*/_data /data/vm'
```

The games moved from `/mnt/games` to `/data/games`, so the applications that
keep a path there need it changed by hand. This repository sets none of
these paths. Change them in the graphical session:

- Steam: in Settings > Storage, add the library `/data/games/SteamLibrary`
  and remove the one in `/mnt/games`. Then start one game.
- Hydra Launcher: set the download folder to `/data/games/hydra/downloads`.
- Cemu: in the game paths, replace `/mnt/games` with `/data/games`.
- Longshot: open the Ocarina of Time ROM again from `/data/games/roms`.
- qBittorrent: save new downloads in `/data/games/Downloads`.

`/data/games/recomps` replaces `/mnt/games/recomps` for RecompLauncher's
games. Then run `task up` in mapa-do-acerto and open an Orca worktree.

#### Going back

Going back keeps what you wrote on the data disk since step 1.6. It copies the
games to the external disk and the other areas to their old copies on the
system disk, switches to the generation that step 1.7 recorded, and recreates
the ext4 data disk from the external disk. It works until step 1.9 deletes the
old copies.

Run it on a text console with the graphical session logged out, unlike
step 1.4. Switching back unmounts `~/.cache`, `~/repos` and the worktrees,
and an unmount fails while a process holds a file there: the graphical
session always holds files in `~/.cache`. Stop the same writers as in
step 1.4, and reboot after it prints `BACK-OK`.

It does not keep `/data/vm`, `/data/models`, `/data/scratch` outside
`evidence` or `/data/work` outside `orca`. Copy what you need from them by
hand first.

The copies use `--delete`, so an area that is not mounted would empty its
copy. The block first checks that each source is its subvolume of the data
disk, and stops otherwise.

```sh
mounted() { [ "$(findmnt -rn -M "$1" -S PARTLABEL=disk-storage-data -o FSROOT)" = "$2" ] ||
  { echo "$1 is not $2 of the data disk: stop." >&2; return 1; }; }
mounted /data/games /@games && mounted /data/scratch /@scratch &&
  mounted /data/containers /@containers && mounted ~/repos /@repos &&
  mounted ~/orca/workspaces /@work/orca &&
  sudo mkdir -p /media/hd4tb && { mountpoint -q /media/hd4tb || sudo mount LABEL=hd4tb /media/hd4tb; } &&
  sudo systemctl stop docker.socket docker.service &&
  sudo rsync -aHAX --delete --exclude=/nix-config-evidence/ /data/games/ /media/hd4tb/games/ &&
  sudo rsync -aHAX --delete /data/scratch/evidence/ /media/hd4tb/games/nix-config-evidence/ &&
  sudo rsync -aHAXx --delete /data/containers/docker/ /var/lib/docker/ &&
  sudo rsync -aHAXx --delete --exclude=/.snapshots/ ~/repos/ ~/repos.nv2/ &&
  sudo rsync -aHAXx --delete ~/orca/workspaces/ ~/orca/workspaces.nv2/ && echo SAVED-OK
```

Go on only if it prints `SAVED-OK`. The previous system may refuse to
activate on the Btrfs data disk, and `NIXOS_NO_CHECK=1` skips that check:

```sh
sudo nix-env -p /nix/var/nix/profiles/system --switch-generation "$(cat ~/fel64-step1/previous)" &&
  sudo env NIXOS_NO_CHECK=1 /nix/var/nix/profiles/system/bin/switch-to-configuration switch &&
  rmdir ~/repos ~/orca/workspaces ~/.cache &&
  mv ~/repos.nv2 ~/repos && mv ~/orca/workspaces.nv2 ~/orca/workspaces && mv ~/.cache.nv2 ~/.cache &&
  nv3=/dev/disk/by-path/pci-0000:02:00.0-nvme-1 &&
  sudo wipefs -a "$nv3"-part[0-9]* && sudo wipefs -a "$nv3" &&
  echo 'type=linux' | sudo sfdisk --label gpt "$nv3" && sudo udevadm settle &&
  sudo mkfs.ext4 -U 8701a071-fed6-475b-a14c-40ef8e46e76a "$nv3"-part1 &&
  sudo mount /mnt/games && sudo rsync -aHAX /media/hd4tb/games/ /mnt/games/ &&
  sudo systemd-tmpfiles --create && sudo systemctl start docker.socket docker.service &&
  echo BACK-OK
```

In Steam, add `/mnt/games/SteamLibrary` again. Since step 1.8, `zaros`
refuses to activate while the data disk is present but not Btrfs. After going
back, revert the commit of step 1.8, which brings back
`hosts/zaros/data-disk-ext4.nix`, or run step 1 again. This command names
that commit:

```sh
git log -1 --format=%H --diff-filter=D -- hosts/zaros/data-disk-ext4.nix
```

Before step 1.5, going back takes only `sudo mount /mnt/games` and
`sudo systemctl start docker.socket`. Between steps 1.5 and 1.7, run only the
second block from `rmdir` on, or from `nv3=` on when step 1.6 has not renamed
the old copies yet.

### 1.8 Make the step permanent

Step 1.7 activates the `zaros-data-btrfs` output, and `zaros` keeps the ext4
data disk. Once the checks of step 1.7 pass, merge the change that makes the
two one output: `zaros` imports `hosts/zaros/data-disk.nix` and
`hosts/zaros/storage.nix` (now `data-disk-services.nix`),
`hosts/zaros/data-disk-ext4.nix` and the `zaros-data-btrfs` output go, the
output of step 2 imports `zaros`, and the heavy jobs of `AGENTS.md` move to
`/data/scratch` and `/data/vm`. Before the merge, check that the toplevel of
`zaros` is the running system:

```sh
[ "$(nix eval --raw .#nixosConfigurations.zaros.config.system.build.toplevel.outPath)" = \
  "$(readlink -f /run/current-system)" ] && echo SAME-OK
```

Then `make switch` changes nothing. That change is pull request #46
(FEL-64).

### 1.9 Delete the old copies

After a few days on the new layout, delete what the system disk still holds
of the moved data, and the stores that the caches replaced:

```sh
rm -rf ~/repos.nv2 ~/orca/workspaces.nv2 ~/.cache.nv2 ~/.npm ~/.local/share/pnpm/store ~/fel64-step1
chmod -R u+w ~/go/pkg/mod && rm -rf ~/go/pkg/mod
sudo rm -rf /var/lib/docker /var/lib/ollama/models
df -h /
```

The cache variables apply on the macbook too, so delete `~/go/pkg/mod`,
`~/.npm` and the old pnpm store there as well. Keep the copy on the external
disk until step 2 is over.

## Step 2: reinstall without network

Step 2 reinstalled the system disk on Btrfs on 13 December 2026 (FEL-93),
from the `zaros-btrfs` output of commit `091b379`. That output then became
`zaros`, which this step now installs. The reinstalled system lacked the btop
change of pull request #47, merged after the staging. A switch to
`zaros-btrfs` brought it in the same evening, and `zaros` now builds that same
system, so a switch to `zaros` changes nothing. Run this step again to
reinstall the system disk on the same layout, for example after the disk is
replaced. The data disk keeps every file it holds.

The installer needs no network when it gets everything already built. Build
the host's Disko script and system on the running host, and copy both into a
binary cache on a disk the reinstall keeps. The installer then evaluates
nothing. `disko --flake` and `nixos-install --flake` evaluate the flake, and
they fetch its inputs from the network.

The steps below reinstall Zaros on the layout of
`hosts/zaros/system-disk.nix`. The staging directory is
`/data/scratch/migration` on the data disk, whose contents the reinstall
keeps. Step 2.1 creates it and stages what the first boot needs and the data
that the reinstall keeps. Copying the staging to an encrypted container on the
external disk is optional. Step 2.3 restores the
staging before the first boot, so no service starts on empty state.

Before step 2.1, check that the SOPS age key, whose public key is `&main` in
`.sops.yaml`, has a copy off the system disk and the data disk, for example
on the macbook or in Bitwarden. It is the only key that decrypts the secrets
of this repository. Without that copy and without the optional copy to the
external disk, a data disk that fails after the Disko script of step 2.3
takes it. If there is no such copy, copy `/data/scratch/migration/host` to a
USB stick once step 2.1 stages it. It holds a few MB and takes seconds; keep
the stick as safe as the key.

### 2.1 Stage on the running host

Copy the host state that the first boot needs: the SOPS age key, the UID and
GID allocations in `/var/lib/nixos`, the SSH host keys, the machine ID and
the host's credential key, `/var/lib/systemd/credential.secret`. The
credential key decrypts what `systemd-creds` encrypted, such as libvirt's
secrets key. Then build the Disko script and the system, copy both into a
binary cache and check the cache. Run these commands from a checkout of this
repository.

systemd creates the credential key when something first encrypts with it, as
`virt-secret-init-encryption.service` does at libvirt's first start. If
`sudo ls /var/lib/systemd/credential.secret` finds no file, nothing needs
it: leave it out of the `rsync` below, the `ls` of step 2.2 and the `cmp` of
step 2.4. `systemd-creds` may also seal a credential to the TPM. The staged
key then decrypts it only on the same mainboard; after a mainboard or TPM
change, step 2.4 tells what to do when libvirt fails.

```sh
staging=/data/scratch/migration
mkdir -p "$staging"
sudo rsync -aHAX --relative /var/lib/sops-age /var/lib/nixos /etc/ssh/ssh_host_* \
  /etc/machine-id /var/lib/systemd/credential.secret "$staging/host/"
nix build --no-link --print-out-paths \
  .#nixosConfigurations.zaros.config.system.build.diskoScript > "$staging/disko"
nix build --no-link --print-out-paths \
  .#nixosConfigurations.zaros.config.system.build.toplevel > "$staging/toplevel"
systemd-run --user --scope --quiet -- \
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

`--scope` keeps the copy in the calling shell's namespaces, so it does not
replace the host-namespace run above.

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

Then stage the data that the reinstall keeps: `/home` and the Tailscale,
Bluetooth, libvirt and NetworkManager state. Nothing may write to them during
the copy, and nothing written after it survives the reinstall. Log out of the
graphical session, log in on a text console with Ctrl+Alt+F3, stop Docker
and every user service, then list your processes:

```sh
sudo systemctl stop docker.socket docker.service
systemctl --user stop claude-remote-control.service
ps -u "$USER" -o pid,comm
```

Go on only if `ps` lists nothing but the console's shell, `ps` itself and the
user manager, `systemd` and `(sd-pam)`. Stop any other process first, and run
`ps` again. Then copy. `rsync -x` stays on the system disk, so it leaves out
`~/repos`, `~/.cache`, `~/Videos` and the worktrees, which live on the data
disk. The check prints nothing when the copy is complete.

```sh
staging=/data/scratch/migration
sudo rsync -aHAXx /home "$staging/data/" &&
  sudo rsync -aHAX --relative /var/lib/tailscale /var/lib/bluetooth /var/lib/libvirt \
    /etc/NetworkManager/system-connections "$staging/data/" &&
  out=$(sudo rsync -aHAXxn --itemize-changes /home "$staging/data/") && [ -z "$out" ] &&
  echo HOME-OK
```

Go on only if it prints `HOME-OK`, and do not log in to the graphical session
again before the reinstall. Make the optional copy below first if you want
it. Then shut down and boot the installer.

#### Optional: copy the staging to the external disk

Step 2 does not erase the data disk, so the staging stays there without this
copy. The copy protects the staged files against a data disk or a staging
that fails between the Disko script of step 2.3 and `INSTALL-OK`. The Disko
script has then erased the old system. Without the copy, the staging holds
the only copy of the SOPS age key, the SSH host keys, the machine ID, the UID
and GID maps, `/home` and the state of Tailscale, Bluetooth, libvirt and
NetworkManager. With the copy, those files survive. Steps 2.2 and 2.3 read
them from the external disk only when the data disk works but its staging is
damaged: step 2.3 also formats the data disk, so it does not run without it.
The external disk is slow, and most of the copy is `/home`.

The staging holds the SOPS age key, which decrypts every secret of this
repository, and the SSH keys of the host and of `~/.ssh`. On the external
disk it goes into a LUKS container, a file sized to the staging that
`cryptsetup` asks a new passphrase for. zaros does not install `cryptsetup`,
so build it from the checkout first; the installer has its own. Run this
block from the checkout too.

```sh
mkdir -p ~/fel64-step2
nix build --out-link ~/fel64-step2/cryptsetup --inputs-from . nixpkgs#cryptsetup.bin
cs=~/fel64-step2/cryptsetup/bin/cryptsetup
sudo mkdir -p /media/hd4tb /run/fel64-migration
sudo mount LABEL=hd4tb /media/hd4tb
size=$(( $(sudo du -sxm /data/scratch/migration | cut -f1) * 11 / 10 + 1024 ))M
sudo truncate -s "$size" /media/hd4tb/migration.luks &&
  sudo "$cs" luksFormat --batch-mode /media/hd4tb/migration.luks &&
  sudo "$cs" open /media/hd4tb/migration.luks fel64-migration &&
  sudo mkfs.ext4 -q /dev/mapper/fel64-migration &&
  sudo mount /dev/mapper/fel64-migration /run/fel64-migration &&
  sudo rsync -aHAX /data/scratch/migration /run/fel64-migration/ &&
  sudo umount /run/fel64-migration && sudo "$cs" close fel64-migration &&
  sudo umount /media/hd4tb && echo COPY-OK
```

Go on only if it prints `COPY-OK`.

### 2.2 Check the disks in the installer

Boot the installer in UEFI mode. Nothing is erased in this step, and a reboot
returns to the old system. Mount the staging subvolume at `/staging`, outside
`/mnt`, because the Disko script unmounts everything under `/mnt` first.

If the data disk does not mount, stop here and reboot into the old system:
nothing is erased yet. Step 2.3 formats and mounts the data disk too, so it
cannot run without it, and its block stops before the Disko script when the
data disk is missing.

If the data disk mounts but its staging is damaged, and the Disko script of
step 2.3 has not run, nothing is erased yet either. Without the optional copy
of step 2.1, reboot into the old system, delete the cache, which holds no
secrets, and run step 2.1 again with `-I` added to each `rsync` that copies
and `-c` to the `rsync` that checks for `HOME-OK`. `rsync` otherwise skips a
file whose size and time did not change, and `nix copy` skips a path that the
cache lists. Delete nothing else from the staging.

```sh
sudo rm -r /data/scratch/migration/cache
```

With the optional copy, open the external disk's container instead, which
holds the same `migration` directory, and skip the `mount` line below:

```sh
mkdir -p /hd4tb /staging
mount -o ro LABEL=hd4tb /hd4tb
cryptsetup open --readonly /hd4tb/migration.luks fel64-migration
mount -o ro /dev/mapper/fel64-migration /staging
```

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
blkid /dev/disk/by-partlabel/disk-storage-data
# The host state and the data that step 2.3 restores, and the boot mode:
host=/staging/migration/host
data=/staging/migration/data
ls -l "$host/var/lib/sops-age/keys.txt" "$host"/etc/ssh/ssh_host_* "$host/etc/machine-id" \
  "$host/var/lib/nixos/uid-map" "$host/var/lib/nixos/gid-map" \
  "$host/var/lib/systemd/credential.secret"
ls -d "$data/home/felipe" "$data/var/lib/tailscale" \
  "$data/var/lib/bluetooth" "$data/var/lib/libvirt" "$data/etc/NetworkManager/system-connections"
ls -d /sys/firmware/efi
```

Go on only if all of these are true:

- `nix store verify` printed `CACHE-OK`. Otherwise reboot into the old system
  and repair the cache as step 2.1 describes.
- The `for dev in` line names one disk, the system disk:
  `pci-0000:10:00.0-nvme-1`, the KINGSTON SNV2S1000G of 931.5 GiB. The script
  also formats and mounts the data disk. On a disk that already has its
  partition, filesystem and subvolumes, it only rewrites the partition's GPT
  entry with the same name and type and a new partition UUID, which nothing
  mounts by. The kernel may warn that it still uses the old partition table.
- `blkid` shows the data disk's partition with `LABEL="data"` and
  `TYPE="btrfs"`.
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
step 2.2 again in that shell first. It also stops before the Disko script
when the data disk's partition is missing or not Btrfs: the script would erase
the system disk and then fail on the data disk, or format it.

```sh
# Erases the system disk without asking, then mounts the new layout on /mnt.
: "${host:?}" "${data:?}" "${disko:?}" "${system:?}" &&
  { [ "$(blkid -s TYPE -o value /dev/disk/by-partlabel/disk-storage-data)" = btrfs ] ||
    { echo "The data disk is missing or not Btrfs: reboot into the old system." >&2; false; }; } &&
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
`/data/scratch/migration/data` until you have checked that the new system
holds your files and that its services work.

To go back before the block runs, reboot into the old system. After the
Disko script, the old system disk is gone: run step 2.3 again. If the data
disk's staging is damaged, run it from the external disk's container, which
exists only with the optional copy of step 2.1. Without that copy, a damaged
staging has no way back. Install a new system, restore `~/Documents`, the
Minecraft saves and the RuneLite screenshots from Restic, and take the SOPS
age key from its other copy.

### 2.4 Check the new system

Check that the secrets are decrypted, that the system has the staged keys and
that no unit failed:

```sh
staging=/data/scratch/migration
systemctl --failed
sudo ls /run/secrets
for f in "$staging/host/var/lib/sops-age/keys.txt" "$staging"/host/etc/ssh/ssh_host_* \
  "$staging/host/var/lib/systemd/credential.secret"; do
  sudo cmp "$f" "/${f#"$staging/host/"}"
done
```

Go on to step 2.5 only if `systemctl --failed` lists no unit, `ls` lists the
secrets and `cmp` prints nothing. If `systemctl --failed` lists
`libvirtd.service`, read the next section.

#### Only if libvirtd fails with 243/CREDENTIALS

libvirtd fails this way when it cannot decrypt libvirt's secrets key,
`/var/lib/libvirt/secrets/secrets-encryption-key`, with the host's credential
key. Check the symptom first:

```sh
systemctl status libvirtd --no-pager | grep -F 243/CREDENTIALS
journalctl -b -u libvirtd --no-pager | grep -i 'credential'
```

Go on only if both print a line, such as `status=243/CREDENTIALS` and
`Failed to determine local credential key`. Otherwise libvirtd fails for another
reason, and this section does not apply.

If the staging holds a credential key, the new system lacks it or has another
one, and the `cmp` of step 2.4 reported that. Restore it from the staging:

```sh
staging=/data/scratch/migration
sudo install -m 0400 "$staging/host/var/lib/systemd/credential.secret" /var/lib/systemd/ &&
  sudo systemctl restart libvirtd.service && systemctl is-active libvirtd
```

Go on to step 2.5 once it prints `active`.

Without the old credential key, libvirt's secrets key is lost. That happens
when the staging holds no credential key, or when libvirtd still fails after
the restore because the secrets key is also sealed to a TPM that changed. The
reinstall of 13 December 2026 did not stage the credential key, and libvirtd
failed this way. Then delete libvirt's secrets key, and
`virt-secret-init-encryption.service` creates a new one with a new credential
key:

```sh
sudo rm /var/lib/libvirt/secrets/secrets-encryption-key
sudo systemctl restart virt-secret-init-encryption.service
sudo systemctl restart libvirtd.service
systemctl is-active libvirtd
```

Go on to step 2.5 once it prints `active`. The secrets that libvirt stored
with the old key, which `sudo virsh secret-list` lists, no longer decrypt: set
each value again with `virsh secret-set-value`.

### 2.5 Delete the staging

The staged host state holds the SOPS age key, which decrypts every secret of
this repository, the SSH host keys and the credential key. Delete it once
step 2.4 has shown that the new system has them:

```sh
staging=/data/scratch/migration
sudo rm -r "${staging:?}/host"
```

The cache, `disko` and `toplevel` hold no secrets. Delete them when you no
longer want to reinstall from them:

```sh
rm -r /data/scratch/migration/cache /data/scratch/migration/disko /data/scratch/migration/toplevel
```

Once you have checked the new system, delete the staged data:

```sh
sudo rm -r /data/scratch/migration/data
```

Only if you made the optional copy of step 2.1, delete its `cryptsetup` build
and the external disk's container, which also holds the host state:

```sh
rm -r ~/fel64-step2
sudo mkdir -p /media/hd4tb && sudo mount LABEL=hd4tb /media/hd4tb &&
  sudo rm /media/hd4tb/migration.luks && sudo umount /media/hd4tb
```
