{self, ...}: {
  perSystem = {pkgs, ...}: {
    linuxPackages = {
      caddy =
        (pkgs.caddy.withPlugins {
          plugins = [
            "github.com/caddy-dns/cloudflare@v0.2.4"
            # The trusted_proxies source; pinned to a commit because upstream publishes no tags.
            "github.com/WeidiDeng/caddy-cloudflare-ip@f53b62aa13cb7ad79c8b47aacc3f2f03989b67e5"
            "github.com/hslatman/caddy-crowdsec-bouncer/http@v0.15.2"
            "github.com/hslatman/caddy-crowdsec-bouncer/appsec@v0.15.2"
          ];
          hash = "sha256-pjzpbwzyZ5MpgRVc3xEok/541riqAniEXcyyvfLin+Q=";
          # The CrowdSec bouncer's http/appsec plugins share one root go.mod, so build-info reports the parent module path and withPlugins' install check false-positives.
          doInstallCheck = false;
        }).overrideAttrs (caddy: {
          # xcaddy writes the building Go's version into go.mod, so the hash would change with every Go release.
          src = caddy.src.overrideAttrs (src: {
            buildPhase =
              src.buildPhase
              + ''
                (cd buildenv* && go mod edit -go=1.27.0)
              '';
          });
        });
    };
  };

  # Caddy parses every request from the internet: it keeps the right to bind 80 and 443 and may write only its state and logs.
  nixos.modules.base = {
    config,
    lib,
    ...
  }: {
    systemd.services = lib.mkIf config.services.caddy.enable {
      caddy.serviceConfig =
        self.lib.sandbox
        // {
          # The packaged unit also grants CAP_NET_ADMIN, which only HTTP/3 uses; the empty entry clears its list.
          AmbientCapabilities = ["" "CAP_NET_BIND_SERVICE"];
          CapabilityBoundingSet = ["CAP_NET_BIND_SERVICE"];
        };
    };
  };
}
