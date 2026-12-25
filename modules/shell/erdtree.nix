{
  inputs,
  lib,
  ...
}: {
  # Built from the fork's source with this flake's nixpkgs: the fork's own package makes every host evaluate a second one.
  perSystem = {pkgs, ...}: {
    packages.erdtree = pkgs.rustPlatform.buildRustPackage {
      pname = "erdtree";
      inherit ((lib.importTOML "${inputs.erdtree}/Cargo.toml").package) version;
      src = inputs.erdtree;
      cargoLock.lockFile = "${inputs.erdtree}/Cargo.lock";
      nativeBuildInputs = [pkgs.installShellFiles];
      # The fork's CI runs them.
      doCheck = false;
      postInstall = ''
        installShellCompletion --cmd erd \
          --bash <($out/bin/erd --no-config --completions bash) \
          --fish <($out/bin/erd --no-config --completions fish) \
          --zsh <($out/bin/erd --no-config --completions zsh)
      '';
      meta.mainProgram = "erd";
    };
  };
}
