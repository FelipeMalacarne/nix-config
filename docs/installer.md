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
`/mnt/games/migration` on the games disk, which Disko does not touch. Step 1
below creates it and stages what the first boot needs. Step 3 of the FEL-93
runbook in FEL-64 then stages the data that the reinstall keeps in
`/mnt/games/migration/data`: `/home`, the Docker volumes and the Tailscale,
Bluetooth, libvirt and NetworkManager state. Stage both before you boot the
installer. Step 3 below restores both before the first boot, so no service
starts on empty state.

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
staging=/mnt/games/migration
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
staging=/mnt/games/migration
bad=/nix/store/<hash>-<name>   # as nix store verify or the loop names it
nix-store --verify-path "$bad" || sudo nix-store --repair-path "$bad"
narinfo=$staging/cache/$(basename "$bad" | cut -d- -f1).narinfo
rm "$staging/cache/$(sed -n 's/^URL: //p' "$narinfo")" "$narinfo"
nix copy --to "file://$staging/cache?compression=zstd" "$bad"
```

Run the `nix store verify` command of step 1 again, and go on only when it
prints `CACHE-OK`.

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
nix store verify --store file:///staging/migration/cache --no-trust --recursive "$disko" "$system" &&
  echo CACHE-OK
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

- `nix store verify` printed `CACHE-OK`. Otherwise reboot into the old system
  and repair the cache as step 1 describes.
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

Restore each Btrfs subvolume with its own `rsync`: `@root`, `@docker`, `@home`
and `@home-cache`. Btrfs refuses a hard link between two subvolumes. The old
`/home` is one ext4 filesystem, and files in `~/.cache` share hard links with
files outside it, such as `~/.cache/opencode` with `~/.bun`. One `rsync -H`
over both subvolumes fails to create those links, skips the files and exits
with code 23. Separate runs copy such a file on each side instead.

The block stops at the first command that fails, and prints `INSTALL-OK` only
when every command succeeded. It stops before the Disko script when `host`,
`data`, `disko` or `system` is empty, for example in a new shell after the SSH
session dropped, and every later line stops on an empty variable too. Run
step 2 again in that shell first.

```sh
# Erases the system disk without asking, then mounts the new layout on /mnt.
: "${host:?}" "${data:?}" "${disko:?}" "${system:?}" &&
  "${disko:?}" &&
  rsync -aHAX "${host:?}/etc" "${host:?}/var" /mnt/ &&
  rsync -aHAX --exclude='/var/lib/docker/*' "${data:?}/etc" "${data:?}/var" /mnt/ &&
  rsync -aHAX "${data:?}/var/lib/docker/volumes" /mnt/var/lib/docker/ &&
  rsync -aHAX --exclude='/home/felipe/.cache/*' "${data:?}/home" /mnt/ &&
  rsync -aHAX "${data:?}/home/felipe/.cache/" /mnt/home/felipe/.cache/ &&
  nix copy --no-check-sigs --from file:///staging/migration/cache --to /mnt "${system:?}" &&
  nixos-install --system "${system:?}" --no-root-passwd --no-channel-copy &&
  umount -R /mnt &&
  echo INSTALL-OK
```

Reboot without the installer only after the block prints `INSTALL-OK`. If it
stops earlier, boot the installer again and repeat from step 2. Keep
`/mnt/games/migration/data` until step 5 of the FEL-93 runbook passes.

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
sudo rm -r "${staging:?}/host"
```

The cache, `disko` and `toplevel` hold no secrets. Delete them when you no
longer want to reinstall from them:

```sh
rm -r /mnt/games/migration/cache /mnt/games/migration/disko /mnt/games/migration/toplevel
```
