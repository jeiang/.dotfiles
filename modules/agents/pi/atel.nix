{
  perSystem = {pkgs, ...}: let
    # atel has no releases; the revision is the version, and bumping it means re-reading internal/adapters/pi.ts.
    rev = "33cec48b66efe43659087c74a75d5e0455596f25";
  in {
    darwinPackages.atel = pkgs.buildGoModule {
      pname = "atel";
      version = builtins.substring 0 7 rev;
      src = pkgs.fetchFromGitHub {
        owner = "grahamhelton";
        repo = "atel";
        inherit rev;
        hash = "sha256-JZTBNCBcvoIlQf63S3GkDGhXHy8aeY+1oYlOoknwgd0=";
      };
      subPackages = ["cmd/atel"];
      vendorHash = "sha256-Iebe5Kd67jR7W/VLn86PzKCQFj+0UC59u7LILktWYj8=";
      ldflags = ["-X main.version=${builtins.substring 0 7 rev}"];
    };
  };
}
