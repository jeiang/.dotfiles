{inputs, ...}: {
  perSystem = {pkgs, ...}: let
    inherit (pkgs.stdenv.hostPlatform) system;
    devshellExec = pkgs.writeShellApplication {
      name = "pi-devshell-exec";
      runtimeInputs = [pkgs.jq pkgs.coreutils];
      text = builtins.readFile ./devshell-exec.sh;
    };
    # llm-agents' pi package is 1.10.0; override it with 1.11.0 and its lock.
    piSrc = pkgs.runCommand "pi-src-with-lock-1.11.0" {} ''
      mkdir -p $out
      tar -xzf ${pkgs.fetchurl {
        url = "https://registry.npmjs.org/@earendil-works/pi-coding-agent/-/pi-coding-agent-1.11.0.tgz";
        hash = "sha256-qNamhK9MZ0Ta/BKnKljoWqGIU09U3uTbA6J346niY44=";
      }} -C $out --strip-components=1
      rm -f $out/npm-shrinkwrap.json
      cp ${./pi-1.11.0-lock.json} $out/package-lock.json
    '';
    piPackage = inputs.llm-agents.packages.${system}.pi.overrideAttrs (_: {
      version = "1.11.0";
      src = piSrc;
      npmDeps = pkgs.fetchNpmDeps {
        src = piSrc;
        hash = "sha256-z/UJ/IBQeyflmc9ca7ZKZfSFApkVPIMZqCzdeQY6fYA=";
        fetcherVersion = 2;
      };
    });
  in {
    packages = {
      pi = inputs.wrapper-modules.lib.wrapPackage (_: {
        inherit pkgs;
        package = piPackage;
        runShell = [
          # Suffix: a devshell's tools still win inside direnv. resvg rasterizes SVG replies for the images extension.
          # Only the language servers nearly every session uses; the rest of the catalog comes through pi-devshell-exec.
          ''export PATH="$PATH:${pkgs.lib.makeBinPath (with pkgs; [resvg devshellExec nixd bash-language-server yaml-language-server])}"''
          # An hour of prompt cache where the provider has it, so a wait on CI or on the user does not cost a write of the whole context.
          ''export PI_CACHE_RETENTION="''${PI_CACHE_RETENTION:-long}"''
        ];
      });
    };
  };
}
