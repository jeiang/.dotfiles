# One private page about all machines, their services, Blocky and the logs, and messages to Discord. Nothing of it stays resident.
{
  inputs,
  self,
  config,
  lib,
  ...
}: let
  agentPort = 9110;
  pagePort = 9111;
  legionServices = config.legion.services;
  inherit (legionServices.lookout) node;
  inherit (config) lookout monitoring;
  probe = p: t:
    {
      http_2xx = "http://${t}";
      tcp_connect = "tcp://${t}";
      dns = "dns://${t}/${self.lib.netbirdDomain}";
    }.${
      p.module
    };
in {
  options = {
    lookout = {
      checks = lib.mkOption {
        type = lib.types.attrsOf lib.types.raw;
        default = {};
        description = "Checks of public addresses, keyed by the name the page shows; each feature adds its own.";
      };
      metrics = lib.mkOption {
        type = lib.types.attrsOf lib.types.raw;
        default = {};
        description = "Prometheus endpoints as `targets`, with the rules and graphs for them; each feature adds its own.";
      };
    };
    monitoring.probes = lib.mkOption {
      type = lib.types.attrsOf (lib.types.submodule {
        options = {
          module = lib.mkOption {type = lib.types.enum ["http_2xx" "tcp_connect" "dns"];};
          targets = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            description = "`host:port` targets, with a path for http_2xx.";
          };
          status = lib.mkOption {
            type = lib.types.int;
            default = 200;
          };
        };
      });
      default = {};
      description = "Checks of private backend addresses; each feature adds its own.";
    };
  };

  config = {
    flake.lib = {
      # Where the collecting node reaches a service port; empty while that node is mesh-only without a peer entry.
      monitoringTargets = service: key: path: let
        address = self.lib.serviceAddress node service;
      in
        lib.optional (address != null) "${address}:${toString legionServices.${service}.ports.${key}}${path}";
      lookoutMeshUrl = "http://${self.lib.serviceMeshAddress "lookout"}:${toString pagePort}";
    };

    legion.services.lookout = {
      node = "zantark";
      module = "lookout";
      units = ["lookout-collect"];
      ports.page = pagePort;
    };

    netbird.meshFlows.lookout = map (port: {inherit port;}) [agentPort pagePort];

    nixos.modules = {
      base = {
        config,
        lib,
        ...
      }: {
        imports = [inputs.lookout.nixosModules.default];

        options.monitoredUnits = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = ''
            systemd units that lookout watches. In a name with `*` it stands for
            any run of characters; a name without must exist. Each module adds
            the units it owns.
          '';
        };

        config = {
          assertions = let
            timed = map (t: lib.removeSuffix ".timer" t + ".service") (config.systemd.targets.timers or {wants = [];}).wants;
            names = builtins.filter (n: !lib.hasInfix "@." n) (builtins.attrNames config.systemd.units ++ timed);
          in
            map (pattern: {
              assertion = lib.hasInfix "*" pattern || builtins.elem pattern names;
              message = "monitoredUnits: ${pattern} matches no systemd unit";
            })
            config.monitoredUnits;
          monitoredUnits = ["lookout*.service" "lookout*.socket"];

          services.lookout.agent = {
            enable = true;
            port = agentPort;
            units = let
              # An instance of a template has no unit of its own in the configuration, only a timer that is wanted.
              timed = map (t: lib.removeSuffix ".timer" t + ".service") (config.systemd.targets.timers or {wants = [];}).wants;
              names = builtins.filter (n: !lib.hasInfix "@." n) (builtins.attrNames config.systemd.units ++ timed);
              matching = pattern:
                if lib.hasInfix "*" pattern
                then builtins.filter (n: builtins.match (builtins.replaceStrings ["\\*"] [".*"] (lib.escapeRegex pattern)) n != null) names
                else [pattern];
            in
              lib.unique (lib.concatMap matching config.monitoredUnits);
          };
        };
      };

      artemis.services.lookout.agent.smart = true;

      lookout = {config, ...}: let
        secrets = lib.genAttrs ["alertmanager/discord-webhook" "alertmanager/healthchecks-ping-url"] (_: {sopsFile = ../monitoring/secrets.yaml;});
      in {
        sops = {inherit secrets;};

        services.lookout.collector = {
          enable = true;
          port = pagePort;
          address = "${self.lib.netbirdPeers.${node}}:";
          hosts =
            lib.concatMapAttrs (name: _: let
              address = self.lib.legionAddress node name;
            in
              lib.optionalAttrs (address != null) {
                ${name} = {
                  address = "${address}:${toString agentPort}";
                  note = lib.concatStringsSep ", " (builtins.attrNames (lib.filterAttrs (_: s: s.node == name) legionServices));
                  # These servers idle below 10%.
                  maxCpu = 20;
                };
              })
            self.lib.legionNodes
            // {
              artemis = {
                address = "${self.lib.netbirdPeers.artemis}:${toString agentPort}";
                note = "home server";
              };
            };
          checks =
            lookout.checks
            // lib.concatMapAttrs (name: p:
              lib.listToAttrs (map (t:
                  lib.nameValuePair name {
                    url = probe p t;
                    inherit (p) status;
                  })
                p.targets))
            monitoring.probes;
          metrics = lib.mapAttrs (_: m: removeAttrs m ["targets"] // {url = builtins.head m.targets;}) (lib.filterAttrs (_: m: m.targets != []) lookout.metrics);
          blocky = lib.genAttrs' (self.lib.monitoringTargets "blocky" "http" "") (lib.nameValuePair legionServices.blocky.node);
          alerts = {
            webhookFile = config.sops.secrets."alertmanager/discord-webhook".path;
            pingFile = config.sops.secrets."alertmanager/healthchecks-ping-url".path;
            link = "https://${self.lib.netbirdProxyHost "lookout"}";
          };
        };
      };
    };
  };
}
