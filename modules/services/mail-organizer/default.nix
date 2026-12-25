{
  self,
  inputs,
  ...
}: let
  stateDir = "/var/lib/mail-organizer";
  port = 8490;
  metricsPort = 9490;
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
    ...
  }: let
    secret = name: config.sops.secrets."mail-organizer/${name}".path;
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
        # Workers AI bills the tokens the model reads against a daily neuron
        # allowance; mail-organizer stops asking once its budget is spent.
        accountId = "e8d099aca38b1b37141193746aefa7ef";
        apiTokenFile = secret "cloudflare";
        # Confident verdicts file mail; each is recorded for the review page.
        autoFile = true;
      };
      accounts = {
        icloud = {
          preset = "icloud";
          login = "aidan@aidanpinard.co";
          passwordFile = secret "icloud";
          # Chosen with `mail-organizer eval --verdicts`; a change of model needs a new look.
          threshold = 0.5;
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

    monitoredUnits = ["mail-organizer.service"];

    persistence.directories = [
      {
        directory = stateDir;
        user = "mail-organizer";
        group = "mail-organizer";
        mode = "0700";
      }
    ];
    backups.persist.paths = [stateDir];

    sops.secrets = lib.genAttrs ["mail-organizer/icloud" "mail-organizer/gmail" "mail-organizer/cloudflare"] (_: {
      sopsFile = ./secrets.yaml;
      mode = "0400";
      restartUnits = ["mail-organizer.service"];
    });
  };
}
