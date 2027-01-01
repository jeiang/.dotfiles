{
  inputs,
  self,
  ...
}: {
  imports = [
    inputs.git-hooks-nix.flakeModule
    inputs.treefmt-nix.flakeModule
  ];
  perSystem = {
    pkgs,
    lib,
    config,
    self',
    ...
  }: {
    treefmt.config = {
      programs = {
        actionlint.enable = true;
        alejandra.enable = true;
        deadnix.enable = true;
        shellcheck = {
          enable = true;
          # writeShellApplication adds this script's shebang and runs shellcheck on it at build time.
          excludes = ["modules/agents/pi/devshell-exec.sh"];
        };
        shfmt.enable = true;
        stylua.enable = true;
        zizmor.enable = true;
      };
      settings = {
        excludes = [".tack/default.nix"];
        # The treefmt check builds without network, and a local run must find what it finds.
        formatter.zizmor.options = ["--offline"];
      };
    };

    # `--inputs-from .` cannot see tack pins, so these are flake outputs.
    packages = {
      inherit (pkgs) dnscontrol hcloud jq pinact rsync;
      garret-ci = inputs.garret.packages.${pkgs.stdenv.hostPlatform.system}.garret-ci;
      nb-nix = inputs.nb-nix.packages.${pkgs.stdenv.hostPlatform.system}.nb-nix;
      pocket-id-nix = inputs.pocket-id-nix.packages.${pkgs.stdenv.hostPlatform.system}.pocket-id-nix;
      tack = inputs.tack.packages.${pkgs.stdenv.hostPlatform.system}.tack;
    };

    pre-commit = {
      # statix and treefmt already run as their own flake checks.
      check.enable = false;
      settings = {
        package = pkgs.prek;
        hooks = {
          editorconfig-checker = {
            enable = true;
            # sops owns the shards' bytes.
            excludes = [self.lib.sopsShardRegex];
          };
          gitleaks.enable = true;
          statix = {
            enable = true;
            # Explicit file names skip statix.toml's ignore, and .tack is generated.
            excludes = [".tack/"];
          };
          treefmt = {
            enable = true;
            package = config.treefmt.build.wrapper;
          };
          topology = {
            enable = true;
            entry = "./scripts/check-topology.sh";
            language = "system";
            pass_filenames = false;
            files = "^(modules/|docs/topology/|flake\\.nix|\\.tack/).*";
          };
          impure = {
            enable = true;
            entry = "./scripts/check-impure.sh";
            language = "system";
            pass_filenames = true;
            files = "\\.(nix|sh|ya?ml|toml)$|(^|/)justfile$";
            excludes = ["scripts/check-impure.sh"];
          };
        };
      };
    };

    devShells.default = pkgs.mkShell {
      name = "system";
      # age-plugin-yubikey panics on a NotWellFormed locale when LANG/LC_ALL
      # are empty or "C" (e.g. a fresh macOS shell), which breaks sops.
      LANG = "en_US.UTF-8";
      shellHook = config.pre-commit.installationScript;
      packages = with pkgs; [
        config.treefmt.build.wrapper
        self'.packages.helix
        self'.packages.git
        self'.packages.tack
        # The tests wait for file events, and determinate-nixd turns those off on /nix, where builds run.
        (inputs.deploy-rs.packages.${pkgs.stdenv.hostPlatform.system}.default.overrideAttrs (lib.optionalAttrs pkgs.stdenv.hostPlatform.isDarwin {
          preCheck = "export TMPDIR=/private/tmp";
        }))
        age-plugin-se
        age-plugin-yubikey
        curl
        disko
        dnscontrol
        fd
        fzf
        hcloud
        jq
        just
        nh
        nixd
        sops
        ssh-to-age
        statix
      ];
    };
  };
}
