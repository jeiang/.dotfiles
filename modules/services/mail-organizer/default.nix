{
  self,
  inputs,
  ...
}: let
  stateDir = "/var/lib/mail-organizer";
  port = 8490;
  metricsPort = 9490;
in {
  flake.lib.mailOrganizerPort = port;

  netbird.meshFlows.mail-organizer = [{port = metricsPort;}];

  lookout.metrics.mail-organizer = {
    targets = ["${self.lib.netbirdPeers.artemis}:${toString metricsPort}/metrics"];
    rules = {
      "an account was not read for an hour" = {
        metric = "mail_organizer_last_pass_success_timestamp_seconds";
        when = "older";
      };
      "mail could not be moved" = {
        metric = ''mail_organizer_apply_total{result="failed"}'';
        within = 1800;
      };
    };
    graphs = {
      filed = {
        title = "Mail: messages filed";
        unit = "/h";
        series.filed = {
          metric = "mail_organizer_filed_total";
          as = "rate";
          times = 3600;
        };
      };
      inbox = {
        title = "Mail: messages in the inboxes";
        series.messages.metric = "mail_organizer_inbox_messages";
      };
    };
  };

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
