let
  # Gives up quietly before a unit's start timeout, and the unit then starts as it would have.
  wait = pkgs: name: check:
    pkgs.writeShellScript name ''
      until ${check} || ((SECONDS >= 45)); do
        ${pkgs.coreutils}/bin/sleep 1
      done
    '';
in {
  # Each is an ExecStartPre. A switch that restarts NetBird leaves the tunnel and this host's address in it missing for some
  # seconds, and auto-upgrade rolls back when a unit fails meanwhile.
  flake.lib = {
    # For a unit that connects to another host as it starts.
    waitForPort = pkgs: address: port:
      wait pkgs "wait-for-port" ''${pkgs.coreutils}/bin/timeout 2 "$BASH" -c ': <>/dev/tcp/${address}/${toString port}' 2>/dev/null'';

    # For a unit that listens on this host's own NetBird address.
    waitForAddress = pkgs: address:
      wait pkgs "wait-for-address" "${pkgs.gnugrep}/bin/grep -qwF ${address} /proc/self/net/fib_trie";
  };
}
