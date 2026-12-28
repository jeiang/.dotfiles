{
  inputs,
  lib,
  ...
}: let
  checker = inputs.systemd-nix.lib;

  # A unit file as { section -> directive -> values }. A line without "=" becomes a directive that systemd does not know.
  parse = text: let
    lines = map lib.trim (lib.splitString "\n" (lib.replaceStrings ["\\\n"] [" "] text));
    read = acc: line: let
      header = builtins.match "\\[(.*)]" line;
      directive = map lib.trim (builtins.match "([^=]*)=?(.*)" line);
    in
      if header != null
      then acc // {section = lib.head header;}
      else acc // {directives = acc.directives ++ [{${acc.section}.${lib.head directive} = lib.last directive;}];};
    start = {
      section = "";
      directives = [];
    };
  in
    lib.zipAttrsWith (_: lib.zipAttrs) (lib.foldl' read start (lib.filter (line: builtins.match "([#;].*)?" line == null) lines)).directives;
in {
  # NixOS writes a misspelled directive or a malformed value into the unit, and systemd skips that line and starts the unit without it.
  nixos.modules.base = {config, ...}: let
    # nixpkgs can have a newer systemd than the checker knows.
    systemd = checker.forVersion (lib.min checker.version (lib.toInt (lib.versions.major config.systemd.package.version)));

    errors = scope: units:
      lib.concatLists (lib.mapAttrsToList (
        name: unit:
          # As a drop-in: only the build finds out whether a unit extends one from a package, and then it need not be complete.
          map (error: "${scope}${name} (systemd ${toString systemd.version}): ${error}") (systemd.checkDropIn name (parse unit.text)).errors
      ) (lib.filterAttrs (_: unit: unit.enable && unit.text != null) units));
  in {
    assertions = map (message: {
      assertion = false;
      inherit message;
    }) (errors "" config.systemd.units ++ errors "user " config.systemd.user.units ++ errors "initrd " config.boot.initrd.systemd.units);
  };
}
