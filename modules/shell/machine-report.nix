_: {
  perSystem = {pkgs, ...}: {
    linuxPackages.machine-report = pkgs.writeShellApplication {
      name = "machine-report";
      runtimeInputs = with pkgs; [
        coreutils
        gawk
        gnused
        hostname
        iproute2
        util-linux
      ];
      text = builtins.readFile ./machine-report/machine-report.sh;
    };
  };
}
