{
  # cubic treats every drop as congestion and regrows slowly across the
  # high-latency home<->Hetzner path, capping one stream well under link
  # speed. fq_codel stays as the qdisc; BBR paces internally.
  nixos.modules.base = {
    boot = {
      kernelModules = ["tcp_bbr"];
      kernel.sysctl = {
        "net.ipv4.tcp_congestion_control" = "bbr";
        "net.ipv4.tcp_wmem" = "4096 16384 16777216";
        # Probe for PMTU black holes on both WireGuard and direct inter-host paths.
        "net.ipv4.tcp_mtu_probing" = 1;
      };
    };
  };
}
