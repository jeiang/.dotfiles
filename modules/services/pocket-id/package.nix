{
  perSystem = {pkgs, ...}: {
    # Pinned ahead of nixpkgs, which still carries 2.19.3. Drop this file once nixpkgs has 3.2.0 or later.
    linuxPackages.pocket-id = (pkgs.pocket-id.override {pnpm_11 = pkgs.pnpm_12;}).overrideAttrs (final: prev: {
      version = "3.2.0";
      src = pkgs.fetchFromGitHub {
        owner = "pocket-id";
        repo = "pocket-id";
        tag = "v${final.version}";
        hash = "sha256-yOCAb7bWNqfNTLtPEGZEN5Ul50SPbgPkHmOVpKbImAQ=";
      };
      vendorHash = "sha256-6YJ0K5KQ+k6WOs5eBBSFRiHdwtp1Z7aJmfA79vmWdxI=";
      ldflags = [
        "-X github.com/pocket-id/pocket-id/backend/internal/version.Current=${final.version}"
        "-buildid=${final.version}"
      ];
      frontend = prev.frontend.overrideAttrs {
        pnpmDeps = pkgs.fetchPnpmDeps {
          inherit (final) pname version src;
          pnpm = pkgs.pnpm_12;
          fetcherVersion = 5;
          hash = "sha256-T5qyPwyJAksGtwfD2s+WflDPcTHbKmERT02MG3MUuOU=";
        };
      };
    });
  };
}
