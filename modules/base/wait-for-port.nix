{
  # An ExecStartPre for a unit that needs another host as it starts. A switch that restarts NetBird leaves the tunnel down
  # for some seconds, and auto-upgrade rolls back when a unit fails meanwhile. It gives up quietly before the start timeout.
  flake.lib.waitForPort = pkgs: address: port:
    pkgs.writeShellScript "wait-for-port" ''
      until ${pkgs.coreutils}/bin/timeout 2 "$BASH" -c ': <>/dev/tcp/${address}/${toString port}' 2>/dev/null || ((SECONDS >= 45)); do
        ${pkgs.coreutils}/bin/sleep 1
      done
    '';
}
