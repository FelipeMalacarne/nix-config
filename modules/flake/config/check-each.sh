# Builds each flake check of this system in its own `nix build`, one at a time.
# `nix flake check` evaluates every check in one process, which has reached
# 17 GB on zaros. Before each check it waits until `can-start-worker` answers
# `sim`. Under a systemd user manager, each build runs in a transient unit
# capped at MemoryHigh=10G with no swap; elsewhere, such as on the MacBook, it
# runs directly without a cap. Written for macOS's bash 3.2 as well.
set -euo pipefail

nix=$(command -v nix)
system=$("$nix" eval --impure --raw --expr builtins.currentSystem)
# Only the names: evaluating the checks themselves is what each build does.
names=$("$nix" eval --raw ".#checks.$system" --apply 'checks: builtins.concatStringsSep " " (builtins.attrNames checks)')
read -r -a checks <<<"$names"

if command -v systemd-run >/dev/null && systemctl --user show-environment >/dev/null 2>&1; then
  run=(systemd-run --user --pipe --wait --quiet --collect --same-dir -p MemoryHigh=10G -p MemorySwapMax=0 --)
else
  echo 'check-each: no systemd user manager; builds run without a memory cap.' >&2
  run=()
fi

gate=$(command -v can-start-worker || true)
if [[ -z $gate ]]; then
  echo 'check-each: can-start-worker is not installed; checks start without waiting.' >&2
fi

passed=()
failed=()
total=${#checks[@]}
for check in "${checks[@]}"; do
  if [[ -n $gate ]]; then
    until answer=$("$gate" 10); do
      echo "check-each: $answer; asking again in 30 s." >&2
      sleep 30
    done
  fi
  echo "check-each: [$((${#passed[@]} + ${#failed[@]} + 1))/$total] $check" >&2
  if ${run[@]+"${run[@]}"} "$nix" build --no-link ".#checks.$system.$check"; then
    passed+=("$check")
  else
    failed+=("$check")
  fi
done

echo "check-each: ${#passed[@]} of $total checks passed."
if ((${#failed[@]})); then
  echo "check-each: failed: ${failed[*]}"
  exit 1
fi
