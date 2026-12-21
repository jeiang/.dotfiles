{
  perSystem = {pkgs, ...}: {
    # Pinned ahead of nixpkgs, which still carries 1.19.0: 1.19.1 accepts the RPC
    # server's PKCS#12 certificate, whose MacData omits the default iteration
    # count, so 1.19.0 panics on startup and never serves.
    linuxPackages.hath-rust = pkgs.hath-rust.overrideAttrs (_: rec {
      version = "1.19.1";
      src = pkgs.fetchFromGitHub {
        owner = "james58899";
        repo = "hath-rust";
        tag = "v${version}";
        hash = "sha256-cofQLTv1r6yLKZuAbb3iOU8P+0FRG4ITSseWSqpRkY8=";
      };
      cargoHash = "sha256-CNebGPgXgg1DmxUHFddpdhPctITb2fCWiHS9/NJTOyM=";
    });
  };
}
