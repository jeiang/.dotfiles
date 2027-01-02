{
  self,
  inputs,
  config,
  lib,
  ...
}: let
  peers = self.lib.netbirdPeers;
  services = config.legion.services;
  nameserver = ip: port: {
    inherit ip port;
    ns_type = "udp";
  };
  inherit (services) blocky;

  # The policies allow these between any Legion machines, so a re-enrolled peer needs no policy edit.
  meshFlows = lib.concatLists (builtins.attrValues config.netbird.meshFlows);
  meshPorts = proto: map toString (lib.sort lib.lessThan (lib.unique (map (f: f.port) (builtins.filter (f: f.proto == proto) meshFlows))));

  rule = name: r:
    {
      inherit name;
      enabled = true;
      action = "accept";
      bidirectional = false;
      protocol = "all";
    }
    // r;
  policy = name: r: {
    inherit name;
    description = "";
    enabled = true;
    rules = [(rule name r)];
    source_posture_checks = [];
  };
  resource = name: {
    id = name;
    type = "subnet";
  };

  # ESP32 boards at home that run netbird-esp32. They share a metric: a board with a
  # better one would keep its clients for up to 90 s after a power cut, instead of 40.
  boards = ["esp32-1" "esp32-2"];
  boardRouter = {
    peer_groups = ["esp32"];
    masquerade = true;
    metric = 100;
    enabled = true;
  };

  # Location tags. Each zone's group routes its own exit, "VPN via <zone>".
  # A group, not a peer, is the router, so a router can be deleted and
  # re-enrolled (a peer used as a router cannot be).
  nodesOn = provider: builtins.attrNames (lib.filterAttrs (_: n: n.provider == provider) self.lib.legionNodes);
  zones = {
    hetzner-us-east = {
      name = "Hetzner (us-east)";
      peers = nodesOn "hetzner";
      users = "vpn";
    };
    linode-atl = {
      name = "Linode (Atlanta)";
      peers = nodesOn "linode";
      users = "vpn";
    };
    trinidad = {
      name = "Trinidad";
      peers = ["artemis"];
      routers.esp32 = boardRouter;
      users = "vpn";
    };
  };

  netbird = {
    netbird = {
      server = "https://${self.lib.netbirdDomain}";
      prune = lib.genAttrs ["posture_checks" "groups" "dns_zones" "dns_records" "networks" "network_resources" "network_routers" "nameserver_groups" "policies" "setup_keys" "proxy_domains" "proxy_tokens" "services" "service_users" "tokens"] (_: true);

      account.settings = {
        network_range = self.lib.netbirdMeshCidrv4;
        network_range_v6 = self.lib.netbirdMeshCidrv6;
        dns_domain = self.lib.netbirdDnsDomain;
        ipv6_enabled_groups = ["All"];
        # Groups are NetBird's own; Pocket ID only decides who may sign in
        # (its NetBird OIDC client is limited to the `netbird` group).
        jwt_groups_enabled = false;
        jwt_groups_claim_name = "groups";
        jwt_allow_groups = [];
        groups_propagation_enabled = true;
        regular_users_view_blocked = true;
        peer_login_expiration_enabled = true;
        peer_login_expiration = 86400;
        peer_inactivity_expiration_enabled = false;
        peer_inactivity_expiration = 600;
        peer_hostname_collision_rejected = false;
        peer_expose_enabled = true;
        peer_expose_groups = ["zakkart"];
        routing_peer_dns_resolution_enabled = true;
        lazy_connection_enabled = false;
        agent_network_only = false;
        metrics_push_enabled = true;
        # Post-quantum preshared keys on every peer that supports them; the others stay on plain WireGuard.
        pq_mlkem_mode = "permissive";
        # Clients from NetBird's own Windows or macOS installer follow the servers; NixOS and a Mac without that installer's receipt ignore this.
        auto_update_version = self.packages.x86_64-linux.netbird.version;
        auto_update_always = true;
        local_mfa_enabled = false;
        extra = {
          peer_approval_enabled = false;
          user_approval_required = false;
          network_traffic_logs_enabled = false;
          network_traffic_packet_counter_enabled = false;
        };
      };
      dns_settings.disabled_management_groups = [];

      groups =
        {
          # The Legion setup key also adds new enrollments here.
          Legion.peers = builtins.attrNames peers;
          blocky.peers = [blocky.node];
          zakkart.peers = ["zakkart"];
          # Assigned through users' auto_groups; members are not declared.
          infra_admin = {};
          artemis_services = {};
          vpn = {};
          members = {};
          zakkart_ssh = {};
          # Assigned through the boards' setup keys; members are not declared.
          esp32 = {};
        }
        // lib.mapAttrs (_: z: {inherit (z) peers;}) zones;

      peers =
        lib.mapAttrs (_: ip: {
          inherit ip;
          ssh_enabled = false;
          login_expiration_enabled = false;
          inactivity_expiration_enabled = false;
          approval_required = false;
        })
        peers;

      users = {
        aidan = {
          id = "CiRkNjc3ZmNlYS1jZTgxLTRmYjUtYmQyNC03OWMzZmIyOTkwZjISHXBvY2tldGlkLWQ4dDljY21qa202MDAwOGJhaW4w";
          auto_groups = ["infra_admin" "artemis_services" "vpn" "members"];
        };
        archange = {
          id = "CiRlMWM3MzY4OS04MWRhLTRjZGEtOGRjOS00ZDY0NWVkMDU4ZmESHXBvY2tldGlkLWQ4dDljY21qa202MDAwOGJhaW4w";
          role = "user";
          auto_groups = ["vpn" "members"];
        };
        justin = {
          id = "CiQ2YjVjZWNmMS00NDZjLTQxYjUtOGU3My0yZmZhZjYzZTg4ZmQSHXBvY2tldGlkLWQ4dDljY21qa202MDAwOGJhaW4w";
          role = "user";
          auto_groups = ["vpn" "members"];
        };
        noel = {
          id = "CiQzYmI2M2UxMi00ZGQ1LTQzYTItYTdjZi00ODllNzkzMjZmNTESHXBvY2tldGlkLWQ4dDljY21qa202MDAwOGJhaW4w";
          role = "user";
          auto_groups = [];
        };
      };

      service_users = {
        nb-nix = {
          role = "admin";
          auto_groups = [];
          tokens.deploy = {
            expires_in = 365;
            renew_before_days = 30;
            sink.command = ["sops" "set" "--value-stdin" "modules/base/sops/secrets.admin.yaml" ''["netbird"]["nb-nix-token"]''];
          };
        };
        ci = {
          name = "cornn-flaek CI checks";
          role = "auditor";
          auto_groups = [];
          tokens.ci = {
            name = "CI Token";
            expires_in = 365;
            renew_before_days = 30;
            sink = {
              command = ["gh" "secret" "set" "NETBIRD_READ_TOKEN" "--repo" "jeiang/.dotfiles"];
              format = "raw";
            };
          };
        };
      };

      # The server keeps the client secret, so none is declared here.
      identity_providers.pocket-id = {
        name = "PocketID";
        type = "pocketid";
        issuer = self.lib.pocketIdUrl;
        client_id = config.pocketId.clients.netbird.id;
      };

      setup_keys =
        {
          legion = {
            name = "Legion";
            type = "reusable";
            usage_limit = 0;
            ephemeral = false;
            revoked = false;
            allow_extra_dns_labels = true;
            auto_groups = ["Legion"];
            sink.command = ["sops" "set" "--value-stdin" "modules/hosts/legion/secrets.yaml" ''["netbird"]["setup-key"]''];
          };
        }
        # Whoever has one of these becomes a router, so each works only once.
        // lib.genAttrs boards (board: {
          type = "one-off";
          auto_groups = ["esp32"];
          sink.command = ["sops" "set" "--value-stdin" "modules/base/sops/secrets.admin.yaml" ''["netbird"]["${board}-setup-key"]''];
        });

      networks =
        {
          home-lan = {
            name = "Home LAN";
            description = "";
            resources.home-network = {
              name = "Home Network";
              address = "192.168.100.0/24";
              description = "";
              enabled = true;
            };
            routers.artemis = {
              peer_groups = ["trinidad"];
              masquerade = true;
              metric = 9999;
              enabled = true;
            };
            routers.esp32 = boardRouter;
          };
        }
        // lib.mapAttrs' (group: z:
          lib.nameValuePair "vpn-${group}" {
            name = "VPN via ${z.name}";
            description = "";
            resources.public-internet = {
              name = "VPN via ${z.name}";
              address = "0.0.0.0/0";
              description = "";
              enabled = true;
            };
            routers =
              {
                exit = {
                  peer_groups = [group];
                  masquerade = true;
                  metric = 9999;
                  enabled = true;
                };
              }
              // z.routers or {};
          })
        zones;

      nameserver_groups = {
        blocky = {
          name = "Blocky";
          description = "";
          primary = true;
          domains = [];
          search_domains_enabled = false;
          enabled = true;
          # Not Legion: its hosts must resolve the NetBird domain through
          # public DNS before their tunnel is up.
          groups = ["members"];
          # Cloudflare is the fallback when Blocky does not answer; on artemis's network Quad9 does not work either.
          nameservers = [
            (nameserver peers.${blocky.node} blocky.ports.dns)
            (nameserver (builtins.head self.lib.cloudflareDns) 53)
          ];
        };
        # Never a search domain: clients would append jeiang.dev to every
        # single-label name, and the jeiang.dev wildcard record answers them all.
        # Cloudflare second: Quad9 drops IPv4 UDP from artemis's shared CGNAT address on both of its addresses.
        quad9 = {
          name = "Quad9 DNS (jeiang.dev overrides)";
          description = "Quad9 DNS Servers";
          primary = false;
          domains = ["jeiang.dev"];
          search_domains_enabled = false;
          enabled = true;
          groups = ["All"];
          nameservers = [
            (nameserver (builtins.head self.lib.quad9) 53)
            (nameserver (builtins.head self.lib.cloudflareDns) 53)
          ];
        };
      };

      # NetBird-only: management resolves these domains to the proxies' tunnel
      # addresses only for peers in access_groups, and denies everyone else.
      services =
        lib.mapAttrs (name: {
          port,
          peer ? "artemis",
          groups ? ["artemis_services"],
          passHost ? false,
        }: {
          domain = self.lib.netbirdProxyHost name;
          mode = "http";
          private = true;
          access_groups = groups;
          targets = [
            {
              target_id = peer;
              target_type = "peer";
              protocol = "http";
              inherit port;
            }
          ];
          pass_host_header = passHost;
        }) {
          media-organizer.port = self.lib.mediaOrganizerPort;
          mail-organizer = {
            port = self.lib.mailOrganizerPort;
            # Its DNS-rebinding check trusts only allowedHosts, and its CSRF check wants Origin to match Host.
            passHost = true;
          };
          qbittorrent = {
            port = self.lib.qbittorrentWebuiPort;
            # qBittorrent rejects a POST whose Origin does not match its Host.
            passHost = true;
          };
          lookout = {
            peer = services.lookout.node;
            port = services.lookout.ports.page;
            # Legion: lookout watches the proxy's listeners through this name.
            groups = ["artemis_services" "Legion"];
          };
        };

      policies =
        {
          blocky-tcp = policy "Blocky DNS Access (TCP)" {
            sources = ["All"];
            destinations = ["blocky"];
            protocol = "tcp";
            ports = [(toString blocky.ports.dns)];
          };
          blocky-udp = policy "Blocky DNS Access (UDP)" {
            sources = ["All"];
            destinations = ["blocky"];
            protocol = "udp";
            ports = [(toString blocky.ports.dns)];
          };
          admin-devices = policy "Admin Devices" {
            sources = ["infra_admin"];
            destinations = ["infra_admin"];
            bidirectional = true;
          };
          admin-to-legion = policy "Admin to Legion" {
            sources = ["infra_admin"];
            destinations = ["Legion"];
          };
          legion-mesh-tcp = policy "Legion Mesh (TCP)" {
            sources = ["Legion"];
            destinations = ["Legion"];
            protocol = "tcp";
            ports = meshPorts "tcp";
          };
          legion-mesh-udp = policy "Legion Mesh (UDP)" {
            sources = ["Legion"];
            destinations = ["Legion"];
            protocol = "udp";
            ports = meshPorts "udp";
          };
          home-network = policy "Home Network Access" {
            sources = ["infra_admin"];
            destinationResource = resource "Home Network";
          };
          zakkart-ssh = policy "zakkart SSH Access" {
            sources = ["zakkart_ssh"];
            destinations = ["zakkart"];
            protocol = "tcp";
            ports = ["22"];
          };
        }
        // lib.mapAttrs' (group: z:
          lib.nameValuePair "vpn-${group}" (policy "VPN via ${z.name} Access" {
            sources = [z.users];
            destinationResource = resource "VPN via ${z.name}";
          }))
        zones;
    };
  };
in {
  options.netbird.meshFlows = lib.mkOption {
    type = lib.types.attrsOf (lib.types.listOf (lib.types.submodule {
      options = {
        port = lib.mkOption {type = lib.types.port;};
        proto = lib.mkOption {
          type = lib.types.enum ["tcp" "udp"];
          default = "tcp";
        };
      };
    }));
    default = {};
    description = ''
      Ports one Legion machine reaches on another over the NetBird mesh,
      keyed by the feature that needs them. Hetzner nodes reach each other
      on the private network, so only flows involving a mesh-only node or
      artemis belong here.
    '';
  };

  config.perSystem = {pkgs, ...}: let
    desired =
      (inputs.nb-nix.lib.evalConfig {
        inherit pkgs;
        modules = [netbird];
      })
      .config
      .netbird
      .desiredFile;
  in {
    # Input to `just netbird-plan` and the NetBird drift check.
    packages.netbird-desired = desired;
    checks.netbird-desired = desired;
  };
}
