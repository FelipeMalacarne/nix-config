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
`/mnt/games/migration` on the games disk, which Disko does not touch.

### 1. Stage on the running host

Copy the host state that the first boot needs: the SOPS age key, the UID and
GID allocations in `/var/lib/nixos`, the SSH host keys and the machine ID.
Then build the Disko script and the system, copy both into a binary cache and
check the cache.

```sh
staging=/mnt/games/migration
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
`systemd-run --user --pipe --wait --quiet -- <command>`.

When `nix store verify` reports a path, check the path in the store with
`nix-store --verify-path`, in the host namespace. Repair it with
`sudo nix-store --repair-path` only when that check fails too. Then delete the
path's entry from the cache and copy it again. `nix copy` skips every path
that the cache already lists, so copying again without deleting the entry
keeps the bad copy.

```sh
path=/nix/store/<hash>-<name>   # as nix store verify reports it
nix-store --verify-path "$path" || sudo nix-store --repair-path "$path"
rm "$staging/cache/$(basename "$path" | cut -d- -f1).narinfo"
nix copy --to "file://$staging/cache?compression=zstd" "$path"
```

Run `nix store verify` again before you go on.

### 2. Check the disks in the installer

Boot the installer. Nothing is erased in this step, and a reboot returns to
the old system. Mount the staging disk at `/staging`, outside `/mnt`, because
the Disko script unmounts everything under `/mnt` first.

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
```

Go on only if all of these are true:

- `nix store verify` reported no path.
- The `by-path` disk that the script names is the system disk:
  `pci-0000:10:00.0-nvme-1`, the KINGSTON SNV2S1000G of 931.5 GiB.
- The staging disk mounted at `/staging` is another disk.

### 3. Erase and install

```sh
# Erases the system disk without asking, then mounts the new layout on /mnt.
"$disko"
rsync -aHAX /staging/migration/host/ /mnt/
nix copy --no-check-sigs --from file:///staging/migration/cache --to /mnt "$system"
nixos-install --system "$system" --no-root-passwd --no-channel-copy
umount -R /mnt
swapoff -a
```

Reboot without the installer. If the Disko script or the install fails, boot
the installer again and repeat from step 2.
