{
  self,
  lib,
  ...
}: {
  perSystem = {
    pkgs,
    system,
    ...
  }: {
    checks = lib.mkMerge [
      (lib.mkIf (system == "x86_64-linux") (
        lib.mapAttrs' (name: nixosConfig: lib.nameValuePair "toplevel-${name}" nixosConfig.config.system.build.toplevel) self.nixosConfigurations
        // {
          statix = pkgs.runCommand "statix-check" {nativeBuildInputs = [pkgs.statix];} ''
            # --config: the build directory holds no statix.toml, so without it the
            # ignore list (which keeps the generated .tack resolver out) is not read.
            statix check --config ${self} ${self}
            touch $out
          '';

          # `tack verify` skips a pin without signers and passes.
          pins-signed = let
            pins = lib.importTOML ../../.tack/pins.toml;
            unsigned = lib.attrNames (lib.filterAttrs (_: pin:
                builtins.match "(github:)?jeiang[:/].*" pin.url != null && (pins.groups.${pin.group or ""}.signers or []) == [])
              pins.inputs);
          in
            assert lib.assertMsg (unsigned == []) "pins of jeiang without signers in .tack/pins.toml: ${toString unsigned}"; pkgs.emptyFile;

          legion-nodes-json = pkgs.runCommand "legion-nodes-json-check" {} ''
            diff -u ${self}/dns/nodes.json ${pkgs.writeText "nodes.json" self.lib.legionNodesJson} \
              || { echo "dns/nodes.json is stale; regenerate it with: just dns-nodes" >&2; exit 1; }
            touch $out
          '';
        }
      ))
      # Only the toplevel: garret push sends its whole closure, which already holds every darwin package zakkart installs.
      (lib.mkIf (system == "aarch64-darwin") {
        zakkart-system = self.darwinConfigurations.zakkart.config.system.build.toplevel;
      })
    ];
  };
}
