{
  nixos.modules = {
    base = {
      services.journald.settings.Journal.SystemMaxUse = "1G";

      # determinate-nixd 3.24 cannot parse one kind of Nix result message and logs a warning with a two-line span for each, mostly binary cache 404s.
      systemd.services.nix-daemon.serviceConfig.LogFilterPatterns = [
        "~Unparsed.Nix.daemon.log.line"
        "~at.src/api/logger[.]rs"
        "~in.determinate_nixd::api::logger::handle_connection"
        "~reaped.child.process.*succeeded"
      ];
    };

    artemis = {
      # logind rejects the version string NixOS writes into every systemd-boot entry, once per entry each time it lists them.
      systemd.services.systemd-logind.serviceConfig.LogFilterPatterns = "~is.not.a.valid.version";
    };
  };
}
