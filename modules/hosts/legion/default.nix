{
  inputs,
  self,
  lib,
  config,
  ...
}: let
  inherit (config.nixos) modules;

  inventory = {
    alda = {
      provider = "hetzner";
      privateIPv4 = "172.17.0.1";
      publicIPv4 = "178.156.226.145";
      publicIPv6 = "2a01:4ff:f0:6b8e::1";
    };

    vida = {
      provider = "hetzner";
      privateIPv4 = "172.17.0.2";
      publicIPv4 = "178.156.201.35";
      publicIPv6 = "2a01:4ff:f0:a1ff::1";
    };

    zantark = {
      provider = "hetzner";
      privateIPv4 = "172.17.0.3";
      publicIPv4 = "178.156.186.147";
      publicIPv6 = "2a01:4ff:f0:c52a::1";
    };

    peria = {
      provider = "hetzner";
      privateIPv4 = "172.17.0.4";
      publicIPv4 = "178.156.191.180";
      publicIPv6 = "2a01:4ff:f0:ca96::1";
    };

    ricklent = {
      provider = "linode";
      privateIPv4 = null;
      publicIPv4 = "23.92.31.67";
      publicIPv6 = "2600:3c02::2000:f4ff:fe3d:6112";
    };
  };

  nodeAddresses = builtins.filter (a: a != null) (lib.concatMap (node: [node.privateIPv4 node.publicIPv4 node.publicIPv6]) (builtins.attrValues inventory));

  octet = "(25[0-5]|2[0-4][0-9]|1?[0-9]?[0-9])";
  isAddress = a:
    if lib.hasInfix ":" a
    then (builtins.tryEval (lib.network.ipv6.fromString a).address).success
    else builtins.match "${octet}([.]${octet}){3}" a != null;

  legionNodes =
    assert lib.assertMsg (builtins.length nodeAddresses == builtins.length (lib.unique nodeAddresses))
    "Legion inventory must not reuse an IP address";
    assert lib.assertMsg (lib.all isAddress nodeAddresses)
    "Legion inventory has a malformed IP address: ${toString (lib.filter (a: !isAddress a) nodeAddresses)}"; inventory;

  # Hetzner nodes reach each other over the private network; every other pair goes over the mesh. Null while the target has no NetBird peer entry.
  legionAddress = from: to:
    if self.lib.hetznerNodes ? ${from} && self.lib.hetznerNodes ? ${to}
    then legionNodes.${to}.privateIPv4
    else self.lib.netbirdPeers.${to} or null;

  legionServices = config.legion.services;
  servicesByNode = nodeName: builtins.filter (s: s.node == nodeName) (lib.mapAttrsToList (name: s: s // {inherit name;}) legionServices);

  # Ordered by service name (attrset order), so the built unit text stays stable.
  moduleNamesFor = nodeName: lib.unique (builtins.filter (m: m != null) (map (s: s.module) (servicesByNode nodeName)));

  publicPortsFor = nodeName: proto:
    lib.unique (map (o: o.port) (builtins.filter (o: o.proto == proto) (lib.concatMap (s: s.publicPorts) (servicesByNode nodeName))));

  publicPortRangesFor = nodeName: proto:
    map (o: {inherit (o) from to;}) (builtins.filter (o: o.proto == proto) (lib.concatMap (s: s.publicPortRanges) (servicesByNode nodeName)));

  nodeHostname = name: "${name}.svr.jeiang.dev";

  serviceAddress = from: service: legionAddress from legionServices.${service}.node;

  serviceMeshAddress = service: self.lib.netbirdPeers.${legionServices.${service}.node};
in {
  flake = {
    lib = {
      inherit legionNodes legionAddress serviceAddress serviceMeshAddress nodeHostname;

      # The public ingress the provider firewall must allow. Reads each node's
      # merged NixOS firewall, not legion.services: a node can open a public
      # port through another module (openssh's default openFirewall, say)
      # without a legion.services entry, and the live firewall must still
      # match it.
      publicRulesFor = node: let
        fw = self.nixosConfigurations.${node}.config.networking.firewall;
        # Every expected rule allows both address families.
        sourceIps = ["0.0.0.0/0" "::/0"];
        single = proto: ports:
          map (port: {
            direction = "in";
            protocol = proto;
            port = toString port;
            inherit sourceIps;
          })
          ports;
        ranged = proto: ranges:
          map (r: {
            direction = "in";
            protocol = proto;
            port = "${toString r.from}-${toString r.to}";
            inherit sourceIps;
          })
          ranges;
      in
        single "tcp" fw.allowedTCPPorts
        ++ single "udp" fw.allowedUDPPorts
        ++ ranged "tcp" fw.allowedTCPPortRanges
        ++ ranged "udp" fw.allowedUDPPortRanges;

      # dns/dnsconfig.js reads this through require(); `just dns-nodes` rewrites the committed dns/nodes.json.
      legionNodesJson =
        builtins.toJSON {
          nodes = lib.mapAttrs (_: node: {inherit (node) publicIPv4 publicIPv6;}) legionNodes;
          hostnames = lib.zipAttrsWith (_: lib.sort lib.lessThan) (
            lib.concatMap (s: map (hostname: {${hostname} = s.node;}) s.publicHostnames) (builtins.attrValues legionServices)
          );
          edge = legionServices.caddy.node;
          websites = self.lib.websiteHostnames;
        }
        + "\n";
    };

    deploy.nodes =
      builtins.mapAttrs (name: _: {
        hostname = nodeHostname name;
        # Bootstrapping a node without the deploy user: deploy .#<name> --ssh-user aidanp --magic-rollback=false
        sshUser = self.lib.deployUser;
        sudo = "sudo -u";
        profiles.system = {
          user = "root";
          path = inputs.deploy-rs.lib.x86_64-linux.activate.nixos self.nixosConfigurations.${name};
        };
      })
      legionNodes;
  };

  nixos = {
    modules.legion = {
      config,
      lib,
      ...
    }: {
      # documentation.man.enable stays on: the toolbox keeps man pages, only the rest of the headless-server bulk goes.
      documentation = {
        nixos.enable = false;
        doc.enable = false;
        info.enable = false;
      };
      xdg = {
        icons.enable = false;
        sounds.enable = false;
        mime.enable = false;
      };
      fonts.fontconfig.enable = false;

      networking = {
        useNetworkd = true;
        nftables.enable = true;
        tempAddresses = "disabled";
        firewall = {
          enable = true;
          allowedTCPPorts = publicPortsFor config.networking.hostName "tcp";
          allowedUDPPorts = publicPortsFor config.networking.hostName "udp";
          allowedTCPPortRanges = publicPortRangesFor config.networking.hostName "tcp";
          allowedUDPPortRanges = publicPortRangesFor config.networking.hostName "udp";
        };
      };

      sops.secrets."netbird/setup-key".sopsFile = ./secrets.yaml;
      monitoredUnits = map (unit: "${unit}.service") (lib.concatMap (s: s.units) (servicesByNode config.networking.hostName));

      backups.jobs = lib.listToAttrs (
        map (s:
          lib.nameValuePair s.name {
            paths = s.backupSet;
            volume =
              if s.volume == null
              then null
              else s.volume.mountpoint;
            pauseUnits = lib.mkDefault (map (u: "${u}.service") s.units);
          })
        (builtins.filter (s: s.backupSet != [])
          (servicesByNode config.networking.hostName))
      );

      boot = {
        kernelParams = [
          # Huge pages make the kernel hold 45 MiB of 2 GiB free, and nothing here uses them.
          "transparent_hugepage=never"
          # A crashed node reboots instead of waiting for the operator.
          "panic=10"
        ];

        kernel.sysctl = {
          "kernel.panic_on_oops" = 1;
          "vm.min_free_kbytes" = 8192;

          # Required by services.netbird's useRoutingFeatures = "both".
          "net.ipv4.ip_forward" = 1;
          "net.ipv6.conf.all.forwarding" = 1;
        };

        tmp.cleanOnBoot = true;
        bcache.enable = false;
      };

      systemd = {
        network.enable = true;
        settings.Manager.RuntimeWatchdogSec = "30s";
        # No unit sets ManagedOOM, so it would watch nothing.
        oomd.enable = false;
      };

      programs.nano.enable = false;

      # A deploy's substitution garbage-collects instead of filling the small root disk.
      nix.settings = {
        min-free = 4 * 1024 * 1024 * 1024;
        max-free = 10 * 1024 * 1024 * 1024;
      };

      nixpkgs.hostPlatform = "x86_64-linux";
      system = {
        # Systems arrive through auto-upgrade or deploy-rs.
        disableInstallerTools = true;
        stateVersion = "25.05";
      };
    };

    configurations =
      builtins.mapAttrs (name: node: {
        module.imports =
          [
            modules.base
            modules.legion
            modules.${node.provider}
            {networking.hostName = name;}
          ]
          ++ map (m: modules.${m}) (moduleNamesFor name);
      })
      legionNodes;
  };
}
