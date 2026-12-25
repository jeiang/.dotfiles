{
  nixos.modules = {
    base = {
      zramSwap.enable = true;
      # Compressed RAM swap is cheap to reach: swap one page at a time, and keep kswapd from over-reclaiming.
      boot.kernel.sysctl = {
        "vm.page-cluster" = 0;
        "vm.watermark_boost_factor" = 0;
      };
    };

    # Small memory and a slow disk: swap early.
    legion.boot.kernel.sysctl."vm.swappiness" = 180;

    # Builds fill the page cache, which the NVMe array refills faster than a swapped-out game server recovers.
    artemis.boot.kernel.sysctl."vm.swappiness" = 60;
  };
}
