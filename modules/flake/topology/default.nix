{
  inputs,
  self,
  lib,
  config,
  ...
}: let
  legionServices = config.legion.services;
  tunnelNode = legionServices.backup-tunnel.node;
  hetznerNodeNames = builtins.attrNames self.lib.hetznerNodes;

  mkMeshInterface = address: {
    wt0 = {
      network = "netbird";
      addresses = [address];
      virtual = true;
      type = "wireguard";
    };
  };

  mkBackupTunnelInterface = host: {
    wg-backup = {
      network = "wg-backup";
      addresses = lib.mkForce self.nixosConfigurations.${host}.config.networking.wireguard.interfaces.wg-backup.ips;
      virtual = true;
      type = "wireguard";
    };
  };

  icons = {
    atuin = "services.atuin";
    blocky = "services.blocky";
    caddy = "services.caddy";
    crowdsec = "services.crowdsec";
    game-ingress = "services.nginx";
    minecraft-server-mc = "services.minecraft";
    monitoring = "services.grafana";
  };
  mkServices = lib.mapAttrs (name: hostnames: {
    inherit name;
    # A line each: a longer text runs over the edge of the card.
    details = lib.genAttrs hostnames (_: {text = "";});
    icon = icons.${name} or ./service.svg;
  });

  servicesOn = node:
    mkServices (lib.mapAttrs (name: s:
        if name == "caddy"
        then builtins.attrNames self.nixosConfigurations.${node}.config.edge.sites
        else s.publicHostnames)
      (lib.filterAttrs (_: s: s.node == node) legionServices));

  wanInterface = node:
    if self.lib.hetznerNodes ? ${node}
    then self.lib.hetznerWanInterface
    else "eth0";

  # artemis has no such list; what it watches and the servers do not is what it runs.
  unitsOn = node: map (lib.removeSuffix ".service") (builtins.filter (u: lib.hasSuffix ".service" u && !lib.hasInfix "*" u) self.nixosConfigurations.${node}.config.monitoredUnits);
in {
  imports = [inputs.nix-topology.flakeModule];

  nixos.modules.base = {
    imports = [inputs.nix-topology.nixosModules.default];
    # They know a few of our services by name and none of the others.
    topology.extractors = {
      services.enable = false;
      nix-minecraft.enable = false;
    };
  };

  perSystem = {pkgs, ...}: {
    topology = {
      pkgs = pkgs.extend (lib.composeExtensions (import "${inputs.nix-topology}/pkgs") (_: prev: {
        elk-to-svg = prev.writeShellApplication {
          name = "elk-to-svg";
          runtimeInputs = [prev.python3 prev.resvg];
          # GitHub's page for a file blocks the fonts and pictures embedded in it: letters become shapes, pictures part of the drawing.
          text = let
            upstream = prev.elk-to-svg.overrideAttrs {
              # A machine is as high as its picture, so the labels of its ports overlap.
              postPatch = "substituteInPlace main.js --replace-fail '[MINIMUM_SIZE]' '[MINIMUM_SIZE, PORTS, PORT_LABELS]'";
            };
          in ''
            out=''${*: -1}
            ${lib.getExe upstream} "$@"
            python3 ${./inline-pictures.py} "$out"
            usvg --coordinates-precision 2 --skip-system-fonts --use-fonts-dir ${prev.jetbrains-mono}/share/fonts/truetype "$out" "$out.shapes"
            mv "$out.shapes" "$out"
          '';
        };
      }));

      modules = [
        ({config, ...}: let
          inherit (config.lib.topology) mkConnection mkConnectionRev mkDevice mkInternet mkRouter;
        in {
          # Each machine shows its services, and network.svg the networks.
          renderers.elk.overviews = {
            services.enable = false;
            networks.enable = false;
          };

          networks = {
            internet.name = "Public addresses";
            netbird = {
              name = "NetBird mesh";
              cidrv4 = self.lib.netbirdMeshCidrv4;
              cidrv6 = self.lib.netbirdMeshCidrv6;
            };
            hetzner-private = {
              name = "Hetzner private network";
              cidrv4 = self.lib.hetznerPrivateCidr;
            };
            artemis-lan = {
              name = "artemis home LAN";
              cidrv4 = "192.168.100.0/24";
            };
            zakkart-lan = {
              name = "zakkart home LAN";
              cidrv4 = "192.168.108.0/24";
            };
            wg-backup.name = "WireGuard backup tunnel";
          };

          nodes = lib.mkMerge [
            (lib.mapAttrs (_: address: {interfaces = mkMeshInterface address;}) self.lib.netbirdPeers)
            (lib.genAttrs hetznerNodeNames (_: {interfaces.${self.lib.hetznerPrivateInterface}.network = "hetzner-private";}))
            (lib.mapAttrs (node: n: {
                services = servicesOn node;
                interfaces.${wanInterface node}.addresses = lib.mkForce [n.publicIPv4 n.publicIPv6];
              })
              self.lib.legionNodes)
            {
              internet =
                lib.recursiveUpdate (mkInternet {
                  connections =
                    map (node: mkConnection node (wanInterface node)) (builtins.attrNames self.lib.legionNodes)
                    ++ map (router: mkConnection router "wan") ["artemis-router" "zakkart-router"];
                }) {
                  interfaces."*".network = "internet";
                };

              artemis = {
                services = mkServices (lib.genAttrs (lib.subtractLists (lib.concatMap unitsOn (builtins.attrNames self.lib.legionNodes)) (unitsOn "artemis")) (_: []));
                interfaces =
                  {
                    enp16s0.network = "artemis-lan";
                  }
                  // lib.recursiveUpdate (mkBackupTunnelInterface "artemis") {
                    wg-backup.physicalConnections = [(mkConnectionRev tunnelNode "wg-backup")];
                  };
              };

              ${tunnelNode}.interfaces = mkBackupTunnelInterface tunnelNode;

              # nix-topology has no darwin module, so zakkart cannot self-describe.
              zakkart = mkDevice "zakkart" {
                info = "MacBook";
                interfaces = {
                  en0.network = "zakkart-lan";
                  wt0 = {
                    network = "netbird";
                    virtual = true;
                    type = "wireguard";
                  };
                };
              };

              artemis-router = mkRouter "router" {
                info = "no IPv4 from outside";
                interfaceGroups = [["lan"] ["wan"]];
                connections.lan = mkConnection "artemis" "enp16s0";
              };
              zakkart-router = mkRouter "router" {
                interfaceGroups = [["lan"] ["wan"]];
                connections.lan = mkConnection "zakkart" "en0";
              };
            }
          ];
        })
      ];
    };
  };
}
