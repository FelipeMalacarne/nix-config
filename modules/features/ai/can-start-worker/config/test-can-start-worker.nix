{
  lib,
  pkgs,
  self,
  evalHome,
  mkAssertCheck,
  package,
}:
let
  installs = home: lib.any (p: lib.getName p == "can-start-worker") home.home.packages;
  evaluation = mkAssertCheck "can-start-worker-evaluation" [
    {
      assertion =
        !installs (evalHome [ ]) && installs (evalHome [ self.modules.homeManager.can-start-worker ]);
      message = "can-start-worker must be installed exactly when its aspect is imported.";
    }
  ];
in
# Each case builds a fake /proc and /sys, runs the script with a 2 s window
# and, once it sleeps between its two samples, applies the second sample.
pkgs.runCommand "can-start-worker" { nativeBuildInputs = [ pkgs.procps ]; } ''
  test -e ${evaluation}
  substitute ${lib.getExe package} "$TMPDIR/can-start-worker" \
    --replace-fail 'proc=/proc' 'proc=$FIXTURE/proc' \
    --replace-fail 'sys=/sys' 'sys=$FIXTURE/sys'
  chmod +x "$TMPDIR/can-start-worker"
  uid=$(id -u)
  gib=$((1024 ** 3))

  # Major, minor, name, then reads (4), writes completed, merged, sectors,
  # milliseconds writing, in flight, milliseconds busy and weighted time.
  diskline() { echo "259 0 $1 0 0 0 0 $2 0 0 $3 0 $4 0"; }

  # A calm machine. / and /nix are on the decoy nvme1n1; /nix/store is a Btrfs
  # subvolume on LUKS (dm-0) over nvme9n1p2.
  calm() {
    export FIXTURE="$TMPDIR/$1"
    local proc="$FIXTURE/proc" sys="$FIXTURE/sys"
    app="$sys/fs/cgroup/user.slice/user-$uid.slice/user@$uid.service/app.slice"
    mkdir -p "$proc/self" "$proc/pressure" "$proc/1" "$proc/2" \
      "$sys/class/block" "$sys/devices/pci/nvme9n1/nvme9n1p2" "$sys/devices/pci/nvme1n1/nvme1n1p2" \
      "$sys/devices/virtual/block/dm-0/slaves" \
      "$app/steam.service" "$app/run-p1-i1.service" "$app/orca-daemon-1.scope"
    cat > "$proc/self/mountinfo" <<'MOUNTS'
  22 1 259:6 / / rw,relatime shared:1 - ext4 /dev/nvme1n1p2 rw
  23 22 0:5 / /proc rw,nosuid shared:2 - proc proc rw
  29 22 259:6 /nix /nix rw,relatime shared:4 - ext4 /dev/nvme1n1p2 rw
  30 29 0:31 /store /nix/store ro,relatime shared:5 - btrfs /dev/dm-0 rw,subvol=/store
  MOUNTS
    touch "$sys/devices/pci/nvme9n1/nvme9n1p2/partition" "$sys/devices/pci/nvme1n1/nvme1n1p2/partition" \
      "$sys/devices/virtual/block/dm-0/slaves/nvme9n1p2"
    ln -s ../../devices/pci/nvme9n1/nvme9n1p2 "$sys/class/block/nvme9n1p2"
    ln -s ../../devices/pci/nvme1n1/nvme1n1p2 "$sys/class/block/nvme1n1p2"
    ln -s ../../devices/virtual/block/dm-0 "$sys/class/block/dm-0"
    { diskline nvme1n1 1000 1000 1000; diskline nvme9n1 1000 1000 1000; } > "$proc/diskstats"
    echo 'pswpin 100' > "$proc/vmstat"
    pressure 0.00 > "$proc/pressure/memory"
    printf 'MemTotal:       31933176 kB\nMemAvailable:   %s kB\n' $((20 * 1048576)) > "$proc/meminfo"
    echo '2.00 3.00 4.00 5/2802 546377' > "$proc/loadavg"
    echo systemd > "$proc/1/comm"
    # Kernel thread whose name merely contains reaper.
    echo oom_reaper > "$proc/2/comm"
    # Steam in the background is not a game.
    echo $((6 * gib)) > "$app/steam.service/memory.current"
    echo $((1 * gib)) > "$app/run-p1-i1.service/memory.current"
    pressure 1.00 > "$app/orca-daemon-1.scope/io.pressure"
    # The decoy disk is busy for the whole window.
    after="$TMPDIR/$1.after"
    mkdir -p "$after"
    { diskline nvme1n1 1100 50000 3000; diskline nvme9n1 1000 1000 1000; } > "$after/diskstats"
    cp "$proc/vmstat" "$after/vmstat"
  }
  pressure() { echo "some avg10=0.00 avg60=$1 avg300=0.00 total=0"; }

  ask() {
    local pid status=0
    "$TMPDIR/can-start-worker" 2 > "$TMPDIR/answer" &
    pid=$!
    until pgrep -P "$pid" -x sleep > /dev/null || ! kill -0 "$pid" 2> /dev/null; do
      sleep 0.05
    done
    cp "$TMPDIR/$1.after/"* "$FIXTURE/proc/"
    wait "$pid" || status=$?
    echo "$1: exit $status: $(cat "$TMPDIR/answer")"
    test "$status" = "$2"
  }
  says() { grep -Fq -- "$1" "$TMPDIR/answer" || { echo "missing: $1" >&2; exit 1; }; }

  calm sim
  ask sim 0
  test "$(cat "$TMPDIR/answer")" = sim

  calm espere
  pressure 6.00 > "$FIXTURE/proc/pressure/memory"
  printf 'MemAvailable:   %s kB\n' $((10 * 1048576)) > "$FIXTURE/proc/meminfo"
  { diskline nvme1n1 1100 50000 3000; diskline nvme9n1 1100 2000 2200; } > "$after/diskstats"
  ask espere 1
  says 'espere: PSI de memória 6.00%; MemAvailable 10 GB; disco nvme9n1 60%'

  calm swap
  echo 'pswpin 5000' > "$after/vmstat"
  ask swap 2
  says 'não: swap-in 2450 pág/s'

  calm disk
  { diskline nvme1n1 1100 50000 3000; diskline nvme9n1 1100 11000 2600; } > "$after/diskstats"
  ask disk 2
  says 'não: disco nvme9n1 80% e escrita 100 ms'

  calm game
  mkdir "$FIXTURE/proc/4242"
  echo reaper > "$FIXTURE/proc/4242/comm"
  ask game 2
  says 'não: job pesado: jogo'

  calm job
  mkdir "$app/run-p2-i2.service"
  echo $((5 * gib)) > "$app/run-p2-i2.service/memory.current"
  ask job 2
  says 'não: job pesado: run-p2-i2.service'

  calm vm
  mkdir "$FIXTURE/proc/4343"
  echo qemu-system-x86 > "$FIXTURE/proc/4343/comm"
  ask vm 2
  says 'não: job pesado: qemu'

  calm io
  pressure 25.00 > "$app/orca-daemon-1.scope/io.pressure"
  ask io 2
  says 'não: I/O dos agentes 25.00%'

  touch "$out"
''
