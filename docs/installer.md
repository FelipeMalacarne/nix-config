# Installer ISO

`nix build .#installer-iso` builds a minimal NixOS installer from
`hosts/installer`. It has flakes enabled, Disko, git, rsync and ZFS. Its sshd
starts on boot and accepts the keys in `my.infrastructure.ssh.authorizedKeys`
for root, so the install can run over SSH.

## Reinstall without network

The installer needs no network when it gets everything already built. Build
the host's Disko script and system on the running host, and copy both into a
binary cache on a disk the reinstall keeps. The installer then evaluates
nothing. `disko --flake` and `nixos-install --flake` evaluate the flake, and
they fetch its inputs from the network.

The steps below reinstall Zaros on its Btrfs layout. The staging directory is
`/mnt/games/migration` on the games disk, which Disko does not touch. Step 3
of the FEL-93 runbook in FEL-64 stages the data that the reinstall keeps in
`/mnt/games/migration/data`: `/home`, the Docker volumes and the Tailscale,
Bluetooth, libvirt and NetworkManager state. Step 1 below stages what the
first boot needs. Stage both before you boot the installer. Step 3 below
restores both before the first boot, so no service starts on empty state.

### 1. Stage on the running host

Copy the host state that the first boot needs: the SOPS age key, the UID and
GID allocations in `/var/lib/nixos`, the SSH host keys and the machine ID.
Then build the Disko script and the system, copy both into a binary cache and
check the cache. Run these commands from a checkout of this repository.

```sh
staging=/mnt/games/migration
mkdir -p "$staging"
sudo rsync -aHAX --relative /var/lib/sops-age /var/lib/nixos /etc/ssh/ssh_host_* \
  /etc/machine-id "$staging/host/"
nix build --no-link --print-out-paths \
  .#nixosConfigurations.zaros-btrfs.config.system.build.diskoScript > "$staging/disko"
nix build --no-link --print-out-paths \
  .#nixosConfigurations.zaros-btrfs.config.system.build.toplevel > "$staging/toplevel"
nix copy --to "file://$staging/cache?compression=zstd" \
  "$(cat "$staging/disko")" "$(cat "$staging/toplevel")"
nix store verify --store "file://$staging/cache" --no-trust --recursive \
  "$(cat "$staging/disko")" "$(cat "$staging/toplevel")"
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

When `nix store verify` reports a path, check the path in the store with
`nix-store --verify-path`, in the host namespace. Repair it with
`sudo nix-store --repair-path` only when that check fails too. Then delete the
path's entry from the cache and copy it again. The entry is the `.narinfo`
file and the NAR file that its `URL` line names. `nix copy` skips every path
that the cache already lists, and it keeps a NAR file that already exists. A
NAR file is named after the hash of its compressed content. When the file is
damaged after `nix copy` wrote it, a new copy has the same name, so a copy
that deletes only the `.narinfo` file keeps the damaged NAR.

```sh
path=/nix/store/<hash>-<name>   # as nix store verify reports it
nix-store --verify-path "$path" || sudo nix-store --repair-path "$path"
narinfo=$staging/cache/$(basename "$path" | cut -d- -f1).narinfo
rm "$staging/cache/$(sed -n 's/^URL: //p' "$narinfo")" "$narinfo"
nix copy --to "file://$staging/cache?compression=zstd" "$path"
```

Run `nix store verify` again before you go on.

### 2. Check the disks in the installer

Boot the installer in UEFI mode. Nothing is erased in this step, and a reboot
returns to the old system. Mount the staging disk at `/staging`, outside
`/mnt`, because the Disko script unmounts everything under `/mnt` first. Run
steps 2 and 3 in one shell, because step 3 uses the variables that step 2
sets.

```sh
mkdir -p /staging
mount -o ro /dev/disk/by-uuid/8701a071-fed6-475b-a14c-40ef8e46e76a /staging
system=$(cat /staging/migration/toplevel)
disko=$(cat /staging/migration/disko)
nix store verify --store file:///staging/migration/cache --no-trust --recursive "$disko" "$system"
nix copy --no-check-sigs --from file:///staging/migration/cache "$disko"
# The disk that the Disko script erases:
grep -m1 -o '/dev/disk/by-path/[^ ";]*' "$(readlink -f "$disko")"
ls -l /dev/disk/by-path/
lsblk -o NAME,MODEL,SIZE,MOUNTPOINTS
# The host state and the data that step 3 restores, and the boot mode:
host=/staging/migration/host
data=/staging/migration/data
ls -l "$host/var/lib/sops-age/keys.txt" "$host"/etc/ssh/ssh_host_* "$host/etc/machine-id" \
  "$host/var/lib/nixos/uid-map" "$host/var/lib/nixos/gid-map"
ls -d "$data/home/felipe" "$data/var/lib/docker/volumes" "$data/var/lib/tailscale" \
  "$data/var/lib/bluetooth" "$data/var/lib/libvirt" "$data/etc/NetworkManager/system-connections"
ls -d /sys/firmware/efi
```

Go on only if all of these are true:

- `nix store verify` reported no path.
- The `by-path` disk that the script names is the system disk:
  `pci-0000:10:00.0-nvme-1`, the KINGSTON SNV2S1000G of 931.5 GiB.
- The staging disk mounted at `/staging` is another disk.
- The first `ls` listed every file, and `keys.txt` is not empty.
- The second `ls` listed every directory. The Disko script erases `/home` and
  the other state on the system disk.
- `/sys/firmware/efi` exists. The installer then runs in UEFI mode, which
  systemd-boot needs to write its boot entry into the EFI variables.

### 3. Erase and install

Restore the top-level trees of `host` and `data`, not the two directories
themselves. `rsync` would otherwise give the root of the new system the owner
and mode of `host` or `data`.

```sh
# Erases the system disk without asking, then mounts the new layout on /mnt.
"$disko"
rsync -aHAX "$host/etc" "$host/var" /mnt/
rsync -aHAX "$data/home" "$data/var" "$data/etc" /mnt/
nix copy --no-check-sigs --from file:///staging/migration/cache --to /mnt "$system"
nixos-install --system "$system" --no-root-passwd --no-channel-copy
umount -R /mnt
```

Reboot without the installer. If the Disko script or the install fails, boot
the installer again and repeat from step 2. Keep `/mnt/games/migration/data`
until step 5 of the runbook passes.

### 4. Delete the staged host state

The staged host state holds the SOPS age key, which decrypts every secret of
this repository, and the SSH host keys. Delete it once the new system runs
with them. Check first that the secrets are decrypted and that the system has
the staged keys:

```sh
staging=/mnt/games/migration
sudo ls /run/secrets
for f in "$staging/host/var/lib/sops-age/keys.txt" "$staging"/host/etc/ssh/ssh_host_*; do
  sudo cmp "$f" "/${f#"$staging/host/"}"
done
```

Go on only if `ls` lists the secrets and `cmp` prints nothing.

```sh
sudo rm -r "$staging/host"
```

The cache, `disko` and `toplevel` hold no secrets. Delete them with
`rm -r "$staging/cache" "$staging/disko" "$staging/toplevel"` when you no
longer want to reinstall from them.
