{
  perSystem = {pkgs, ...}: let
    version = "0.1.88";

    python = pkgs.python3.withPackages (ps:
      with ps; [
        jinja2
        numpy
        psutil
        regex
      ]);
  in {
    # Release tarball of Strata's engine for RDNA4 (gfx1200;gfx1201). It carries Tensile kernels built against the
    # ROCm it ships with but no runtime of its own, so the runtime comes from nixpkgs instead.
    linuxPackages.strata-nemochonk = pkgs.stdenv.mkDerivation {
      pname = "strata-nemochonk";
      inherit version;
      src = pkgs.fetchurl {
        url = "https://github.com/Niko1221/Strata/releases/download/v0.2.36/strata-nemochonk-${version}-linux-x86_64-hip-rx9070.tar.gz";
        sha256 = "a8685fb22e468366c2c3c6100471529e8ab7df5286cd8365649fb6acdd221028";
      };
      sourceRoot = ".";

      nativeBuildInputs = [pkgs.autoPatchelfHook];
      buildInputs = [
        pkgs.stdenv.cc.cc.lib
        pkgs.rocmPackages.clr
        pkgs.rocmPackages.hipblas
        pkgs.rocmPackages.hipblaslt
        pkgs.rocmPackages.rocblas
      ];

      installPhase = ''
        runHook preInstall
        install -Dm755 strata-nemochonk $out/bin/strata-nemochonk
        runHook postInstall
      '';

      meta = {
        description = "Strata's NemoChonk-Nano-95B-A7B engine for RDNA4";
        mainProgram = "strata-nemochonk";
        platforms = ["x86_64-linux"];
      };
    };

    # Strata's serve layer: OpenAI and Anthropic endpoints over the engine's line protocol, plus the converter that
    # turns the model's Hugging Face tokenizer into the directory it reads.
    linuxPackages.strata = pkgs.stdenvNoCC.mkDerivation {
      pname = "strata";
      version = "0.2.36.1";
      src = pkgs.fetchFromGitHub {
        owner = "Niko1221";
        repo = "Strata";
        tag = "v0.2.36.1";
        sparseCheckout = ["terminal"];
        hash = "sha256-5o29GmNBrAE59aIjnNm2DERjiDbZr5SGuH88oJh/dnI=";
      };

      nativeBuildInputs = [pkgs.makeWrapper];

      installPhase = ''
        runHook preInstall
        mkdir -p $out/share/strata
        cp -r terminal $out/share/strata/
        makeWrapper ${python}/bin/python $out/bin/strata-server \
          --add-flags "$out/share/strata/terminal/serve/server.py --engine strata"
        makeWrapper ${python}/bin/python $out/bin/strata-nemochonk-tokenizer \
          --add-flags "$out/share/strata/terminal/tools/nemochonk_tokenizer.py"
        runHook postInstall
      '';

      meta = {
        description = "Strata's OpenAI-compatible serve layer and tokenizer tools";
        mainProgram = "strata-server";
        platforms = ["x86_64-linux"];
      };
    };
  };
}
