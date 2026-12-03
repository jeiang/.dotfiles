{
  self,
  lib,
  config,
  ...
}: let
  hetznerNodeNames = builtins.attrNames self.lib.hetznerNodes;

  volumeServices = builtins.filter (s: s.volume != null) (
    lib.mapAttrsToList (name: s: s // {inherit name;}) config.legion.services
  );

  expected = {
    firewall = {
      name = "legion";
      attachments = hetznerNodeNames;
      rules = lib.unique (lib.concatMap self.lib.publicRulesFor hetznerNodeNames);
    };
    volumes =
      map (s: {
        inherit (s.volume) name sizeGiB;
        inherit (s) node;
      })
      volumeServices;
  };
in {
  flake.lib.hcloudDriftExpectedJson = builtins.toJSON expected + "\n";

  perSystem = {
    pkgs,
    system,
    ...
  }: {
    checks = lib.mkIf (system == "x86_64-linux") {
      hcloud-drift = pkgs.runCommand "hcloud-drift-check" {nativeBuildInputs = [pkgs.jq];} ''
        bash ${./tests/run.sh} ${./check.sh} ${./tests/fixtures} ${pkgs.writeText "hcloud-drift-expected.json" self.lib.hcloudDriftExpectedJson}
        touch $out
      '';
      hcloud-apply = pkgs.runCommand "hcloud-apply-check" {nativeBuildInputs = [pkgs.jq];} ''
        bash ${./tests/apply.sh} ${./apply.sh} ${pkgs.writeText "hcloud-apply-expected.json" self.lib.hcloudDriftExpectedJson}
        touch $out
      '';
    };
  };
}
