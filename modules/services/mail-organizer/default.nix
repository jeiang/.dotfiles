{
  self,
  inputs,
  ...
}: let
  stateDir = "/var/lib/mail-organizer";
  port = 8490;
  metricsPort = 9490;
  llmName = "mail-organizer-llm";
  llmStateDir = "/var/lib/${llmName}";
  llmPort = 8491;
  # Grafana Explore on a Jaeger trace id; `{trace_id}` is filled in by mail-organizer.
  traceUrl = "${self.lib.grafanaPublicUrl}/explore?schemaVersion=1&panes=%7B%22t%22:%7B%22datasource%22:%22victoriatraces%22,%22queries%22:%5B%7B%22refId%22:%22A%22,%22datasource%22:%7B%22type%22:%22jaeger%22,%22uid%22:%22victoriatraces%22%7D,%22query%22:%22{trace_id}%22%7D%5D,%22range%22:%7B%22from%22:%22now-30d%22,%22to%22:%22now%22%7D%7D%7D";
in {
  flake.lib.mailOrganizerPort = port;

  netbird.meshFlows.mail-organizer = [{port = metricsPort;}];

  monitoring.scrape.mail-organizer = {
    type = "app";
    targets = ["${self.lib.netbirdPeers.artemis}:${toString metricsPort}"];
  };

  # The dashboard and alert rules ship with the module.
  nixos.modules.monitoring.imports = [inputs.mail-organizer.nixosModules.default];

  nixos.modules.media = {
    config,
    lib,
    pkgs,
    ...
  }: let
    secret = name: config.sops.secrets."mail-organizer/${name}".path;
    llm = self.lib.llamaServer {
      inherit lib pkgs;
      name = llmName;
      modelsDir = "${llmStateDir}/models";
      servers.route = {
        description = "d1-2B, routing mail down mail-organizer's routing tree";
        model = self.lib.llamaModels.d1;
        port = llmPort;
        # One batch holds a whole question: the email plus every choice with examples.
        args = ["--ctx-size" "16384" "--batch-size" "8192" "--ubatch-size" "8192" "--cache-ram" "0"];
      };
    };
  in {
    imports = [inputs.mail-organizer.nixosModules.default];

    services.mail-organizer = {
      enable = true;
      # Every interface but in no allowedTCPPorts: only the trusted NetBird interface reaches them,
      # and binding the NetBird address fails while netbird restarts.
      listen = "[::]:${toString port}";
      metricsListen = "[::]:${toString metricsPort}";
      allowedHosts = [(self.lib.netbirdProxyHost "mail-organizer")];
      traceUrlTemplate = traceUrl;
      llm = {
        url = "http://127.0.0.1:${toString llmPort}";
        model = "d1-2b-q8";
        # Confident verdicts file mail; each is recorded for the review page.
        autoFile = true;
      };
      accounts = {
        icloud = {
          preset = "icloud";
          login = "aidan@aidanpinard.co";
          passwordFile = secret "icloud";
          threshold = 0.8;
        };
        gmail = {
          preset = "gmail";
          login = "otakuman86@gmail.com";
          passwordFile = secret "gmail";
          # The email card routes this mail more accurately than plain text.
          card = true;
          threshold = 0.85;
        };
      };
      telemetry = {
        enable = true;
        endpoint = self.lib.otlpTracesEndpoint config.networking.hostName;
        sampleRatio = 1.0;
      };
    };

    monitoredUnits = ["mail-organizer.service"] ++ llm.units;

    users = {
      users.${llmName} = {
        isSystemUser = true;
        group = llmName;
      };
      groups.${llmName} = {};
    };
    systemd.services = llm.services;
    # mail-organizer leaves mail for later passes while the model is stopped.
    gaming.pauseUnits = llm.units;

    persistence.directories = [
      {
        directory = stateDir;
        user = "mail-organizer";
        group = "mail-organizer";
        mode = "0700";
      }
      {
        directory = llmStateDir;
        user = llmName;
        group = llmName;
        mode = "0750";
      }
    ];
    backups.persist.paths = [stateDir];

    sops.secrets = lib.genAttrs ["mail-organizer/icloud" "mail-organizer/gmail"] (_: {
      sopsFile = ./secrets.yaml;
      mode = "0400";
      restartUnits = ["mail-organizer.service"];
    });
  };
}
