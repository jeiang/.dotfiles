{
  self,
  lib,
  ...
}: let
  # The host this module belongs to.
  node = "ricklent";
in {
  # Linode's firewall API has no plan/apply tool here: this is the read-only
  # half, so a rule the console sports and the flake does not declare shows up
  # as drift instead of staying invisible.
  flake.lib.linodeFirewallExpectedJson =
    builtins.toJSON {
      instanceIPv4 = self.lib.legionNodes.${node}.publicIPv4;
      rules = lib.unique (self.lib.publicRulesFor node);
    }
    + "\n";

  perSystem = {
    pkgs,
    system,
    ...
  }: {
    checks = lib.mkIf (system == "x86_64-linux") {
      linode-firewall = pkgs.runCommand "linode-firewall-check" {nativeBuildInputs = [pkgs.jq];} ''
        bash ${./tests/run.sh} ${./check.sh} ${pkgs.writeText "linode-firewall-expected.json" self.lib.linodeFirewallExpectedJson}
        touch $out
      '';
    };
  };
}
