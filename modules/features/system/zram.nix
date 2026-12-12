{ self, ... }:
{
  # Compressed swap in RAM. Swapping to zram costs CPU instead of disk I/O, and
  # disk swap, at its lower priority, takes only what zram cannot hold.
  flake.modules.nixos.zram = {
    zramSwap = {
      enable = true;
      algorithm = "zstd";
      memoryPercent = 50;
    };

    boot.kernel.sysctl = {
      # Above 100, reclaim prefers swapping anonymous pages to dropping page
      # cache, because a zram swap-in is cheaper than rereading a file.
      "vm.swappiness" = 180;
      # zram has no seek cost, so swap-in reads one page instead of eight.
      "vm.page-cluster" = 0;
    };
  };

  perSystem =
    { fixtures, mkAssertCheck, ... }:
    let
      inherit (fixtures) baseOnly;
      selected = fixtures.mkFeatureConfig [
        self.modules.nixos.base
        self.modules.nixos.zram
      ];
    in
    {
      checks.zram = mkAssertCheck "zram" [
        {
          assertion = !baseOnly.zramSwap.enable && !(baseOnly.boot.kernel.sysctl ? "vm.swappiness");
          message = "The base profile must not enable zram or tune swap.";
        }
        {
          assertion = selected.zramSwap.enable && selected.zramSwap.algorithm == "zstd";
          message = "Importing zram must enable zstd-compressed zram swap.";
        }
        {
          assertion =
            selected.boot.kernel.sysctl."vm.swappiness" > 100
            && selected.boot.kernel.sysctl."vm.page-cluster" == 0;
          message = "With zram, reclaim must prefer swap to page cache and swap in single pages.";
        }
      ];
    };
}
