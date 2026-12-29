{
  inputs,
  lib,
  config,
  ...
}: let
  # No machine imports an aspect outside `names`, so a misspelled one would drop its settings without a word.
  modulesOption = names:
    lib.mkOption {
      type = lib.types.lazyAttrsOf lib.types.deferredModule;
      default = {};
      apply = modules: let
        unknown = lib.subtractLists names (lib.attrNames modules);
      in
        assert lib.assertMsg (unknown == []) "no machine imports these aspects: ${toString unknown}"; modules;
    };
  configurationsOption = lib.mkOption {
    type = lib.types.lazyAttrsOf (lib.types.submodule {
      options.module = lib.mkOption {
        type = lib.types.deferredModule;
      };
    });
    default = {};
  };
in {
  options = {
    nixos.modules =
      modulesOption (["artemis" "base" "gaming" "hetzner" "impermanence" "legion" "linode" "media" "workstation"]
        ++ lib.catAttrs "module" (lib.attrValues config.legion.services));
    nixos.configurations = configurationsOption;
    darwin.modules = modulesOption ["base" "workstation"];
    darwin.configurations = configurationsOption;
    shared.modules = modulesOption ["base" "workstation"];
  };

  config = {
    nixos.modules = {
      base.imports = [config.shared.modules.base];
      workstation.imports = [config.shared.modules.workstation];
    };
    darwin.modules = {
      base.imports = [config.shared.modules.base];
      workstation.imports = [config.shared.modules.workstation];
    };

    flake.nixosConfigurations =
      lib.mapAttrs (
        _: cfg:
          inputs.nixpkgs.lib.nixosSystem {
            modules = [cfg.module];
          }
      )
      config.nixos.configurations;

    flake.darwinConfigurations =
      lib.mapAttrs (
        _: cfg:
          inputs.nix-darwin.lib.darwinSystem {
            modules = [cfg.module];
          }
      )
      config.darwin.configurations;
  };
}
