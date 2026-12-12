# Says whether this machine can take one more heavy job now: `sim` (exit 0),
# `espere` (exit 1) or `não` (exit 2), followed by the readings that decided.
# It samples for a window (30 s by default) and only reads /proc and /sys.
shopt -s nullglob

proc=/proc
sys=/sys
window=${1:-30}
if [[ ! $window =~ ^[1-9][0-9]*$ ]]; then
  echo "usage: can-start-worker [seconds]" >&2
  exit 64
fi

uid=$(id -u)
app=$sys/fs/cgroup/user.slice/user-$uid.slice/user@$uid.service/app.slice

# The largest avg60 of the `some` lines in the given PSI files.
avg60() {
  awk '$1 == "some" { split($3, a, "="); if (a[2] > max) max = a[2] } END { printf "%.2f\n", max }' "$@" /dev/null
}

# The whole disk under /nix/store, through device-mapper and partitions. NVMe
# names follow probe order, and the Btrfs reinstall moves /nix to a subvolume.
store_disk() {
  local name slaves
  name=$(awk '$5 == "/" || $5 == "/nix" || $5 == "/nix/store" { source[$5] = $(NF - 1) }
    END { print ("/nix/store" in source) ? source["/nix/store"] : ("/nix" in source) ? source["/nix"] : source["/"] }' \
    "$proc/self/mountinfo")
  name=$(basename "$(readlink -f "$name")")
  while slaves=("$sys/class/block/$name/slaves/"*) && ((${#slaves[@]})); do
    name=$(basename "${slaves[0]}")
  done
  if [[ -e $sys/class/block/$name/partition ]]; then
    name=$(basename "$(dirname "$(readlink -f "$sys/class/block/$name")")")
  fi
  echo "$name"
}

disk=$(store_disk)
# Writes completed, milliseconds spent writing, milliseconds busy.
diskstats() {
  awk -v disk="$disk" '$3 == disk { print $8, $11, $13; found = 1 } END { if (!found) print 0, 0, 0 }' "$proc/diskstats"
}
swapins() { awk '$1 == "pswpin" { print $2 }' "$proc/vmstat"; }

read -r writes0 wtime0 busy0 < <(diskstats)
swap0=$(swapins)
sleep "$window"
read -r writes1 wtime1 busy1 < <(diskstats)
swap1=$(swapins)

swapin=$(((swap1 - swap0) / window))
busy=$(((busy1 - busy0) / (window * 10)))
wlat=0
if ((writes1 > writes0)); then
  wlat=$(((wtime1 - wtime0) / (writes1 - writes0)))
fi
mem=$(avg60 "$proc/pressure/memory")
io=$(avg60 "$app"/orca-daemon-*.scope/io.pressure "$app"/*.service/io.pressure)
avail=$(awk '$1 == "MemAvailable:" { print int($2 / 1048576) }' "$proc/meminfo")
load=$(awk '{ print int($2) }' "$proc/loadavg")

# Steam idling in the background costs little; its `reaper` runs only while a
# game does. Transient units from `systemd-run --user` are run-*.service.
heavy=()
# Units and processes can go away while the loops run.
for unit in "$app"/run-*.service; do
  read -r memory 2>/dev/null <"$unit/memory.current" || continue
  if ((memory > 4 * 1024 ** 3)); then
    heavy+=("${unit##*/}")
  fi
done
game=0
qemu=0
for process in "$proc"/[0-9]*; do
  read -r comm 2>/dev/null <"$process/comm" || continue
  case $comm in
    reaper) game=1 ;;
    qemu-system* | .qemu-system*) qemu=1 ;;
  esac
done
((game)) && heavy+=(jogo)
((qemu)) && heavy+=(qemu)

no=()
wait=()
above() { awk -v value="$1" -v limit="$2" 'BEGIN { exit !(value > limit) }'; }
if above "$mem" 10; then
  no+=("PSI de memória $mem%")
elif above "$mem" 5; then
  wait+=("PSI de memória $mem%")
fi
if ((swapin > 1000)); then
  no+=("swap-in $swapin pág/s")
elif ((swapin > 250)); then
  wait+=("swap-in $swapin pág/s")
fi
if ((avail < 8)); then
  no+=("MemAvailable $avail GB")
elif ((avail < 12)); then
  wait+=("MemAvailable $avail GB")
fi
if ((busy > 70 && wlat > 50)); then
  no+=("disco $disk $busy% e escrita $wlat ms")
elif ((busy > 50)); then
  wait+=("disco $disk $busy%")
fi
if above "$io" 20; then
  no+=("I/O dos agentes $io%")
elif above "$io" 10; then
  wait+=("I/O dos agentes $io%")
fi
if ((${#heavy[@]})); then
  no+=("job pesado: ${heavy[*]}")
fi
if ((load > 16)); then
  no+=("load $load")
elif ((load > 12)); then
  wait+=("load $load")
fi

answer() {
  local reason
  printf '%s: %s' "$1" "$2"
  for reason in "${@:3}"; do
    printf '; %s' "$reason"
  done
  echo
}
if ((${#no[@]})); then
  answer não "${no[@]}"
  exit 2
elif ((${#wait[@]})); then
  answer espere "${wait[@]}"
  exit 1
fi
echo sim
