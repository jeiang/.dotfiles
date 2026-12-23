{
  perSystem = {pkgs, ...}: {
    linuxPackages = {
      caddy = pkgs.caddy.withPlugins {
        plugins = [
          "github.com/caddy-dns/cloudflare@v0.2.4"
          # The trusted_proxies source; pinned to a commit because upstream publishes no tags.
          "github.com/WeidiDeng/caddy-cloudflare-ip@f53b62aa13cb7ad79c8b47aacc3f2f03989b67e5"
          "github.com/hslatman/caddy-crowdsec-bouncer/http@v0.14.1"
          "github.com/hslatman/caddy-crowdsec-bouncer/appsec@v0.14.1"
        ];
        hash = "sha256-idTtLWxeZNXw/rKX17MBMmA4t2Vj5NnBmZ1dlbb/q88=";
        # The CrowdSec bouncer's http/appsec plugins share one root go.mod, so build-info reports the parent module path and withPlugins' install check false-positives.
        doInstallCheck = false;
      };
    };
  };

  # Caddy parses every request from the internet: it keeps the right to bind 80 and 443 and may write only its state and logs.
  nixos.modules.base = {
    config,
    lib,
    ...
  }: {
    systemd.services = lib.mkIf config.services.caddy.enable {
      caddy.serviceConfig = {
        # The packaged unit also grants CAP_NET_ADMIN, which only HTTP/3 uses; the empty entry clears its list.
        AmbientCapabilities = ["" "CAP_NET_BIND_SERVICE"];
        CapabilityBoundingSet = ["CAP_NET_BIND_SERVICE"];
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        PrivateMounts = true;
        ProtectClock = true;
        ProtectControlGroups = true;
        ProtectHostname = true;
        ProtectKernelLogs = true;
        ProtectKernelModules = true;
        ProtectKernelTunables = true;
        ProtectProc = "invisible";
        ProtectSystem = "strict";
        RemoveIPC = true;
        # Go reads the interface list over netlink.
        RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX" "AF_NETLINK"];
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        SystemCallArchitectures = "native";
        # The log roller changes the owner of each file it opens or compresses.
        SystemCallFilter = ["@system-service" "~@privileged" "@chown"];
      };
    };
  };
}
