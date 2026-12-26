{self, ...}: let
  s4Endpoint = "https://s3.eu-central-1.s4.mega.io";
  retention = "--keep-daily 7 --keep-weekly 4 --keep-monthly 6";

  # Pruning gets its own unit and schedule: inside the backup unit it would
  # hold the repository lock for the whole backup window, and on Legion it
  # would run while a job's paused units are down.
  maintenanceService = {
    pkgs,
    lib,
    name,
    repository,
    copy,
    passwordFile,
    environmentFile,
  }: {
    description = "Restic prune and integrity check for ${name}";
    # Ordered after the backup unit (not just network-online.target)
    # so a Persistent=true catch-up at boot runs the daily backup
    # first instead of the two units racing for the repository lock.
    after = ["network-online.target" "restic-backups-${name}.service"];
    wants = ["network-online.target"];
    environment = {
      RESTIC_CACHE_DIR = "/var/cache/restic-backups-${name}";
      RESTIC_PASSWORD_FILE = passwordFile;
      RESTIC_REPOSITORY = repository;
    };
    serviceConfig = {
      Type = "oneshot";
      EnvironmentFile = environmentFile;
      ExecStart = [
        # A run that could not remove its lock would fail every later prune; unlock removes only stale locks.
        "${lib.getExe pkgs.restic} unlock"
        "${lib.getExe pkgs.restic} forget --retry-lock 2h --prune ${retention}"
        # The ISO week picks one of 52 fixed slices, so every pack is read about once a year.
        # A copy killed mid-run leaves a stale lock that would fail the check; unlock removes only stale ones.
        (toString (pkgs.writeShellScript "restic-check-${name}" ''
          set -eu
          restic=${lib.getExe pkgs.restic}
          subset="$((10#$(date +%V) % 52 + 1))/52"
          $restic check --retry-lock 2h --read-data-subset="$subset"
          $restic --repo ${copy} unlock
          $restic --repo ${copy} check --retry-lock 2h --read-data-subset="$subset"
        ''))
      ];
    };
  };

  maintenanceTimer = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnCalendar = "weekly";
      RandomizedDelaySec = "12h";
      Persistent = true;
    };
  };

  # artemis holds a second copy of every repository, as `<host>/<job>`, on a drive of its own.
  copyRoot = "/mnt/Mumei/Backup";
  copyPort = 8000;
  copyRepository = server: host: name: "rest:http://${server}:${toString copyPort}/${host}/${name}";

  # Each run sends the snapshot its backup has just made; nothing prunes a copy.
  copyService = {
    pkgs,
    lib,
    name,
    repository,
    copy,
    passwordFile,
    environmentFile,
  }: {
    description = "Restic copy of ${name} to artemis";
    after = ["network-online.target"];
    wants = ["network-online.target"];
    environment = {
      RESTIC_CACHE_DIR = "/var/cache/restic-backups-${name}";
      RESTIC_FROM_REPOSITORY = repository;
      RESTIC_FROM_PASSWORD_FILE = passwordFile;
      RESTIC_REPOSITORY = copy;
      RESTIC_PASSWORD_FILE = passwordFile;
    };
    serviceConfig = {
      Type = "oneshot";
      EnvironmentFile = environmentFile;
      ExecStart = toString (pkgs.writeShellScript "restic-copy-${name}" ''
        set -eu
        restic=${lib.getExe pkgs.restic}
        $restic cat config >/dev/null 2>&1 || $restic init --copy-chunker-params
        # A check killed mid-run leaves a stale lock that would fail every later copy; unlock removes only stale ones.
        $restic unlock
        $restic copy --retry-lock 2h latest
      '');
    };
  };
in {
  netbird.meshFlows.backups = [{port = copyPort;}];

  nixos.modules = {
    legion = {
      config,
      lib,
      pkgs,
      ...
    }: let
      cfg = config.backups;

      s4Bucket = "legion-restic-backups";
      repositoryFor = name: "s3:${s4Endpoint}/${s4Bucket}/${config.networking.hostName}/${name}";
      copyFor = name: copyRepository self.lib.netbirdPeers.artemis config.networking.hostName name;

      jobType = lib.types.submodule {
        options = {
          paths = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            description = ''
              Explicit allowlist of paths to back up, inside the service's
              Volume mountpoint when it has one.
            '';
          };
          volume = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            description = ''
              Mountpoint of the Volume the job's paths live on. Guards the
              backup against running while the Volume is not mounted. Null
              for a service that keeps its state on the root disk, where the
              repository is the only copy of it.
            '';
          };
          pauseUnits = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [];
            description = ''
              systemd units to stop before the snapshot and start again after,
              so live SQLite databases are captured consistently.
            '';
          };
          schedule = {
            onCalendar = lib.mkOption {
              type = lib.types.str;
              default = "daily";
            };
            randomizedDelaySec = lib.mkOption {
              type = lib.types.str;
              default = "4h";
            };
          };
          prepareCommand = lib.mkOption {
            type = lib.types.lines;
            default = "";
            description = ''
              Shell run before the snapshot, after the Volume check, such as
              an online copy of a live database into one of the paths.
            '';
          };
        };
      };
    in {
      options.backups.jobs = lib.mkOption {
        type = lib.types.attrsOf jobType;
        default = {};
        description = ''
          Per-service Restic backup jobs, keyed by service name. Legion nodes
          populate them from each `legion.services` entry's backupSet and
          units (modules/hosts/legion/default.nix); by default a backup
          pauses the service's own units.
        '';
      };

      config = lib.mkIf (cfg.jobs != {}) {
        # Create both with `just sops-edit` before a node with any backupSet
        # entry deploys.
        sops.secrets = let
          sopsFile = ./secrets.yaml;
        in {
          "restic/password" = {inherit sopsFile;};
          "restic/s4-env" = {inherit sopsFile;};
        };

        services.restic.backups =
          lib.mapAttrs (name: job: {
            inherit (job) paths;
            repository = repositoryFor name;
            passwordFile = config.sops.secrets."restic/password".path;
            environmentFile = config.sops.secrets."restic/s4-env".path;
            initialize = true;
            timerConfig = {
              OnCalendar = job.schedule.onCalendar;
              RandomizedDelaySec = job.schedule.randomizedDelaySec;
              Persistent = true;
            };
            # An empty list makes the nixpkgs module skip forget/prune here.
            pruneOpts = [];
            extraBackupArgs = ["--retry-lock" "2h"];
            backupPrepareCommand =
              lib.optionalString (job.volume != null) ''
                ${pkgs.util-linux}/bin/mountpoint -q ${job.volume} || { echo "restic-backups-${name}: ${job.volume} is not mounted, refusing to back up an empty directory" >&2; exit 1; }
              ''
              + lib.optionalString (job.pauseUnits != []) ''
                systemctl stop ${lib.concatStringsSep " " job.pauseUnits}
              ''
              + job.prepareCommand;
            backupCleanupCommand = lib.optionalString (job.pauseUnits != []) ''
              systemctl start ${lib.concatStringsSep " " job.pauseUnits}
            '';
          })
          cfg.jobs;

        systemd.services =
          lib.mapAttrs' (name: job:
            lib.nameValuePair "restic-backups-${name}" {
              unitConfig.RequiresMountsFor = lib.optional (job.volume != null) job.volume;
              onSuccess = ["restic-copy-${name}.service"];
            })
          cfg.jobs
          // lib.mapAttrs' (name: _job:
            lib.nameValuePair "restic-maintenance-${name}" (maintenanceService {
              inherit lib name pkgs;
              repository = repositoryFor name;
              copy = copyFor name;
              passwordFile = config.sops.secrets."restic/password".path;
              environmentFile = config.sops.secrets."restic/s4-env".path;
            }))
          cfg.jobs
          // lib.mapAttrs' (name: _job:
            lib.nameValuePair "restic-copy-${name}" (copyService {
              inherit lib name pkgs;
              repository = repositoryFor name;
              copy = copyFor name;
              passwordFile = config.sops.secrets."restic/password".path;
              environmentFile = config.sops.secrets."restic/s4-env".path;
            }))
          cfg.jobs;

        systemd.timers =
          lib.mapAttrs' (name: _:
            lib.nameValuePair "restic-maintenance-${name}" maintenanceTimer)
          cfg.jobs;
      };
    };

    # Any module registers persisted paths to back up; only artemis backs up /persist.
    base = {
      config,
      lib,
      ...
    }: {
      config = {
        monitoredUnits = ["restic-backups-*.service" "restic-backups-*.timer" "restic-maintenance-*.service" "restic-maintenance-*.timer" "restic-copy-*.service"];

        # A switch draws new delays for the timers, which starts a waiting backup at once, and it starts the units
        # that backup has just stopped, which fails both. So a backup waits for the upgrade, and the upgrade must end.
        systemd.services.auto-upgrade = {
          before = lib.mapAttrsToList (name: _: "restic-backups-${name}.service") config.services.restic.backups;
          serviceConfig.TimeoutStartSec = "1h";
        };
      };

      options.backups.persist = {
        paths = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = ''
            Live paths backed up from /persist: each is a persistence.* path,
            lies inside one, or holds only persistence.* paths.
          '';
        };
        homePaths = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Like `paths`, relative to the operator's home.";
        };
        exclude = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Live paths inside `paths` left out of the backup.";
        };
        stopUnits = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [];
          description = "Units stopped while the read-only snapshot is taken.";
        };
      };
    };

    artemis = {
      config,
      lib,
      pkgs,
      ...
    }: let
      cfg = config.backups.persist;

      repository = "s3:${s4Endpoint}/artemis-restic-backups/persist";
      copy = copyRepository "127.0.0.1" config.networking.hostName "persist";
      btrfs = "${pkgs.btrfs-progs}/bin/btrfs";

      # A live path's place under /persist, found through the persistence entry
      # it is, lies inside, or contains; null when no entry covers it.
      storedPath = path: let
        covering = lib.filter (e: e.live == path || lib.hasPrefix "${e.live}/" path || lib.hasPrefix "${path}/" e.live) config.persistence.entries;
        roots = lib.unique (map (e: e.root) covering);
      in
        if lib.length roots == 1
        then lib.removePrefix "/persist/" (lib.head roots + path)
        else null;
      inSnapshot = path: "${cfg.snapshot}/${toString (storedPath path)}";
      stopUnits = lib.concatStringsSep " " cfg.stopUnits;
    in {
      options.backups.persist = {
        # Read-only btrfs snapshot of /persist that restic reads, so it never
        # reads a file while it is written.
        snapshot = lib.mkOption {
          type = lib.types.str;
          default = "/persist/.backup-snapshot";
          readOnly = true;
          internal = true;
        };
      };

      config = {
        backups.persist.paths = map (path: "${config.users.users.${self.lib.facts.userName}.home}/${path}") cfg.homePaths;

        # A path that is not persisted is empty after a reboot, and restic would
        # fail on it rather than quietly shrink the backup.
        assertions =
          map (path: {
            assertion = storedPath path != null;
            message = "backups: ${path} is not a persistence.* path";
          })
          (cfg.paths ++ cfg.exclude);

        sops.secrets = let
          sopsFile = ./secrets.artemis.yaml;
        in {
          "restic/password" = {inherit sopsFile;};
          "restic/s4-env" = {inherit sopsFile;};
        };

        services.restic.backups.persist = {
          inherit repository;
          paths = map inSnapshot cfg.paths;
          exclude = map inSnapshot cfg.exclude;
          passwordFile = config.sops.secrets."restic/password".path;
          environmentFile = config.sops.secrets."restic/s4-env".path;
          initialize = true;
          timerConfig = {
            OnCalendar = "02/6:00";
            RandomizedDelaySec = "15m";
            Persistent = true;
          };
          pruneOpts = [];
          extraBackupArgs = ["--retry-lock" "2h"];
          # Both guards are for a run that was killed before its cleanup: the
          # snapshot outlives the unit, and deleting one that is not there would
          # fail the unit after a successful backup.
          backupPrepareCommand = ''
            set -eu
            if [ -e ${cfg.snapshot} ]; then
              ${btrfs} subvolume delete ${cfg.snapshot}
            fi
            ${lib.optionalString (cfg.stopUnits != []) "systemctl stop ${stopUnits}"}
            ${btrfs} subvolume snapshot -r /persist ${cfg.snapshot}
            ${lib.optionalString (cfg.stopUnits != []) "systemctl start ${stopUnits}"}
          '';
          backupCleanupCommand = ''
            # nixpkgs runs cleanup through ExecStopPost, including prepare/backup failures.
            ${lib.optionalString (cfg.stopUnits != []) "systemctl start ${stopUnits}"}
            if [ -e ${cfg.snapshot} ]; then
              ${btrfs} subvolume delete ${cfg.snapshot}
            fi
          '';
        };

        # The NetBird policies decide who reaches it; append-only keeps any of them from deleting or overwriting a copy.
        services.restic.server = {
          enable = true;
          appendOnly = true;
          listenAddress = toString copyPort;
          dataDir = copyRoot;
          extraFlags = ["--no-auth"];
        };
        monitoredUnits = ["restic-rest-server.service" "restic-rest-server.socket"];

        systemd = {
          services = {
            restic-backups-persist = {
              unitConfig.RequiresMountsFor = ["/persist"];
              onSuccess = ["restic-copy-persist.service"];
            };
            restic-maintenance-persist = maintenanceService {
              inherit copy lib pkgs repository;
              name = "persist";
              passwordFile = config.sops.secrets."restic/password".path;
              environmentFile = config.sops.secrets."restic/s4-env".path;
            };
            restic-copy-persist = copyService {
              inherit copy lib pkgs repository;
              name = "persist";
              passwordFile = config.sops.secrets."restic/password".path;
              environmentFile = config.sops.secrets."restic/s4-env".path;
            };
            # The drive is not always attached, and without it the directory is on the root that every boot wipes.
            restic-rest-server = {
              unitConfig.RequiresMountsFor = [copyRoot];
              serviceConfig.ExecStartPre = "+${pkgs.coreutils}/bin/install -d -o restic -g restic -m 0750 ${copyRoot}";
            };
          };
          timers.restic-maintenance-persist = maintenanceTimer;
        };
      };
    };
  };
}
