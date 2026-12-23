{
  # systemd options for a network daemon that needs only its sockets, its secrets and its own state
  # directories. A unit adds its capabilities and writable paths; `//` replaces a shared key whole.
  flake.lib.sandbox = {
    LockPersonality = true;
    MemoryDenyWriteExecute = true;
    NoNewPrivileges = true;
    PrivateDevices = true;
    PrivateMounts = true;
    PrivateTmp = true;
    ProtectClock = true;
    ProtectControlGroups = true;
    ProtectHome = true;
    ProtectHostname = true;
    ProtectKernelLogs = true;
    ProtectKernelModules = true;
    ProtectKernelTunables = true;
    ProtectProc = "invisible";
    ProtectSystem = "strict";
    RemoveIPC = true;
    # Go reads the interface list over netlink.
    RestrictAddressFamilies = ["AF_INET" "AF_INET6" "AF_UNIX" "AF_NETLINK"];
    RestrictNamespaces = true;
    RestrictRealtime = true;
    RestrictSUIDSGID = true;
    SystemCallArchitectures = "native";
    # A call outside the filter fails instead of killing the service.
    SystemCallErrorNumber = "EPERM";
    # Caddy's log roller changes the owner of each file it opens or compresses.
    SystemCallFilter = ["@system-service" "~@privileged" "@chown"];
  };
}
