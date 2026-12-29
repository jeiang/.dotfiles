{lib, ...}: {
  perSystem = {pkgs, ...}: let
    inherit (pkgs) linux_6_18;

    # tinyconfig with legion.config on top. An option whose conditions are not met disappears without a word, and so does
    # one that does not exist, so this fails when the kernel does not take a line.
    configfile = pkgs.stdenv.mkDerivation {
      name = "legion.config";
      inherit (linux_6_18) src nativeBuildInputs;
      patchPhase = "patchShebangs scripts";
      configurePhase = ''
        make tinyconfig
        ./scripts/kconfig/merge_config.sh -m .config ${./legion.config}
        make olddefconfig
        missing=$(grep -E '^(# )?CONFIG_' ${./legion.config} | while read -r line; do
          case $line in
            "#"*)
              option=$(echo "$line" | cut -d' ' -f2)
              grep -rqE --include='Kconfig*' "^\s*(menu)?config\s+''${option#CONFIG_}(\s|$)" . || echo "no such option: $line"
              ! grep -q "^$option=" .config || echo "still set: $line"
              ;;
            *) grep -qxF -- "$line" .config || echo "not taken: $line" ;;
          esac
        done)
        [ -z "$missing" ] || { echo "$missing"; exit 1; }
      '';
      dontBuild = true;
      installPhase = "cp .config $out";
      dontFixup = true;
    };
  in {
    linuxPackages.legion-kernel = pkgs.linuxManualConfig {
      inherit (linux_6_18) version src;
      inherit configfile;
      # What NixOS asks to know whether a service can work on this kernel; reading configfile would need a build first.
      config = lib.listToAttrs (map (line: let
        option = lib.splitString "=" line;
      in
        lib.nameValuePair (lib.head option) (lib.last option)) (lib.filter (lib.hasPrefix "CONFIG_") (lib.splitString "\n" (builtins.readFile ./legion.config))));
    };
  };
}
