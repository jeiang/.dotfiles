{
  lib,
  self,
  inputs,
  ...
}: let
  # The SQLite index is the only record of what is in the S3 bucket.
  # pusher.nix's default dbPath lives in its StateDirectory.
  dataDir = "/var/lib/garret";
  # Written by the Pusher, which can create files only beside the database.
  backupFile = "${dataDir}/backup.db";

  watermarks = {
    high = 0.95;
    low = 0.85;
  };

  pullerPort = 8081;
  pusherPort = 8082;
  pusherMetricsPort = 9091;
  hostname = self.lib.cacheHostname;
  pushHostname = self.lib.cachePushHostname;
  pullerMetricsPort = 9092;

  pocketIdAudience = "384a5193-a040-4025-a8d3-7815d6269ca2";
in {
  # The Pocket ID client's group restriction gates browser/OIDC pushes.
  pocketId = {
    groups.garret_admin.friendlyName = "Garret Admin";
    clients.garret = {
      id = pocketIdAudience;
      name = "Garret";
      notes = "Personal Nix Cache Server";
      isPublic = true;
      pkceEnabled = true;
      skipConsent = true;
      isGroupRestricted = true;
      allowedUserGroups = ["garret_admin"];
    };
  };

  nixos.modules.workstation = {pkgs, ...}: {
    environment.systemPackages = [inputs.garret.packages.${pkgs.stdenv.hostPlatform.system}.garret];
    # The login token; without it every artemis boot makes `just prepush` wait for a device approval.
    persistence.data.directories = [
      {
        directory = ".config/garret";
        mode = "0700";
      }
    ];
  };

  # /ready/deep reads a byte of a real NAR through a presigned URL,
  # so revoked S3 credentials or an S4 outage fail it; the Pusher's
  # service port is fully token-gated, so its probe targets the
  # metrics listener's /healthz instead.
  monitoring.probes = {
    garret-puller = {
      module = "http_2xx";
      targets = self.lib.monitoringTargets "garret" "puller" "/ready/deep";
    };
    garret-pusher = {
      module = "http_2xx";
      targets = self.lib.monitoringTargets "garret" "pusher-metrics" "/healthz";
    };
  };

  lookout = {
    # nix-cache-info is the first request every substituter client makes. The cache renews its certificate
    # independently of the edge wildcard.
    checks."Nix cache".url = "https://${hostname}/nix-cache-info";

    metrics = let
      perMinute = metric: {
        inherit metric;
        as = "rate";
        times = 60;
      };
      outcomes = title: metric: {
        inherit title;
        unit = "/min";
        stack = true;
        by =
          perMinute metric
          // {
            label = "outcome";
            max = 4;
          };
      };
    in {
      garret = {
        targets = self.lib.monitoringTargets "garret" "pusher-metrics" "/metrics";
        rules =
          {
            "nothing was uploaded for a week" = {
              metric = "garret_uploads_accepted_total";
              when = "stalls";
              within = 7 * 86400;
            };
            "the bucket stays above its high watermark" = {
              metric = "garret_gc_usage_bytes";
              of = "garret_gc_quota_bytes";
              when = "above";
              limit = watermarks.high;
              # GC evicts on its next tick, so only staying above is a fault.
              within = 1800;
            };
            "fsck found damaged rows" = {
              metric = "garret_fsck_findings";
              when = "any";
            };
            "S3 requests fail" = {
              metric = "garret_s3_errors_total";
              limit = 5;
              within = 900;
            };
            "signing keys of an issuer could not be fetched" = {
              metric = "garret_jwks_refresh_failures_total";
              limit = 1;
            };
          }
          // lib.mapAttrs (_: metric: {inherit metric;}) {
            "uploads failed" = "garret_uploads_failed_total";
            "uploads were turned away" = "garret_uploads_shed_total";
            "the garbage collector failed" = "garret_gc_failures_total";
            "the garbage collector found nothing left to delete" = "garret_gc_candidates_exhausted_total";
            "S3 deletes failed" = "garret_s3_delete_failures_total";
            "a valid token was refused" = "garret_auth_unauthorized_total";
          };
        graphs = {
          stored = {
            title = "Binary cache: size";
            unit = "B";
            series = {
              used.metric = "garret_gc_usage_bytes";
              quota.metric = "garret_gc_quota_bytes";
            };
          };
          uploads = {
            title = "Binary cache: uploads";
            unit = "/min";
            stack = true;
            series = {
              accepted = perMinute "garret_uploads_accepted_total";
              failed = perMinute "garret_uploads_failed_total";
            };
          };
          sent = {
            title = "Binary cache: sent to S3";
            unit = "B/s";
            series.sent = {
              metric = "garret_s3_bytes_uploaded_total";
              as = "rate";
            };
          };
        };
      };
      garret-puller = {
        targets = self.lib.monitoringTargets "garret" "puller-metrics" "/metrics";
        rules."reads from the index or S3 failed".metric = "garret_degraded_total";
        graphs = {
          lookups = outcomes "Binary cache: lookups" "garret_narinfo_requests_total" // {room = 3;};
          downloads = outcomes "Binary cache: downloads" "garret_nar_requests_total";
        };
      };
    };
  };

  legion.services.garret = {
    node = "peria";
    module = "garret";
    stateful = true;
    units = ["garret-pusher" "garret-puller" "caddy"];
    ports = {
      puller = pullerPort;
      pusher-metrics = pusherMetricsPort;
      puller-metrics = pullerMetricsPort;
    };
    # cache-push takes one streaming PUT of a whole NAR; Cloudflare rejects
    # bodies over 100 MB.
    publicHostnames = [hostname pushHostname];
    publicPorts = [
      {
        port = 443;
        proto = "tcp";
      }
    ];
    backupSet = [backupFile];
  };

  nixos.modules.garret = {
    config,
    lib,
    pkgs,
    ...
  }: let
    garretAdmin = inputs.garret.packages.${pkgs.stdenv.hostPlatform.system}.garret-admin;

    sopsFile = ./secrets.yaml;

    # GitHub Actions pushers by repository name: the immutable repository id
    # and the workflow refs that may push. garret checks the two lists
    # independently.
    githubPushers = {
      ".dotfiles" = {
        id = "553667153";
        workflows = ["ci.yml@refs/heads/main"];
      };
      garret = {
        id = "1324491067";
        workflows = ["ci.yml@refs/heads/main" "ci.yml@refs/tags/v*"];
      };
      ripper = {
        id = "1380302823";
        workflows = ["release.yml@refs/tags/v*" "ci.yml@refs/heads/main"];
      };
      renpy_proj = {
        id = "1395832586";
        workflows = ["garret.yml@refs/heads/main" "garret.yml@refs/tags/v*"];
      };
      erdtree = {
        id = "1418336240";
        workflows = ["nix.yml@refs/heads/master"];
      };
      cod4-decomp = {
        id = "1407988188";
        workflows = ["nix.yml@refs/heads/main"];
      };
    };

    s3 = {
      bucket = "garret";
      endpointUrl = "https://s3.ca-montreal.megas4.com";
      region = "ca-montreal";
      pathStyle = true;
      credentialsFile = config.sops.templates."garret-s3.env".path;
    };
  in {
    imports = [
      inputs.garret.nixosModules.pusher
      inputs.garret.nixosModules.puller
    ];

    services = {
      garret = {
        pusher = {
          enable = true;
          listen = "0.0.0.0:${toString pusherPort}";
          metricsListen = "0.0.0.0:${toString pusherMetricsPort}";
          inherit s3;
          signingKeyFiles = [config.sops.secrets."garret/signing-key".path];

          # Advertised by /api/v1/discovery; without it `garret login` leaves
          # every client's `garret use` unconfigured.
          pullerEndpoint = "https://${hostname}";

          quotaBytes = 100000000000;
          inherit watermarks;

          # maxInFlightBytes is the real memory bound (a process-wide
          # semaphore over part-sized buffers); partSize must stay at or
          # above S3's 5 MiB multipart minimum.
          limits = {
            maxConcurrentUploads = 32;
            maxInFlightBytes = 268435456; # 256 MiB
            partSize = 33554432; # 32 MiB
            maxPartsInFlight = 2;
          };

          # Read-only audit; lookout reports findings.
          fsck.calendar = "Sun 04:17";

          oidc = [
            {
              issuer = "https://token.actions.githubusercontent.com";
              audience = "https://${pushHostname}/";
              jwks_url = "https://token.actions.githubusercontent.com/.well-known/jwks";
              # Immutable owner id, not the name: names are renameable.
              github_owner_id = "31970261";
              # Release tags are unprotected, so ref_protected stays unset.
              ref_patterns = ["refs/heads/main" "refs/heads/master" "refs/tags/v*"];
              repository_ids = lib.mapAttrsToList (_: repo: repo.id) githubPushers;
              event_names = ["push" "workflow_dispatch"];
              job_workflow_refs = lib.concatLists (lib.mapAttrsToList (name: repo: map (workflow: "jeiang/${name}/.github/workflows/${workflow}") repo.workflows) githubPushers);
              allowed_groups = [];
            }
            # Any token this issuer accepts may push: the client's group
            # restriction is the gate, hence empty allowed_groups. Only the
            # human issuer may set client_id, which discovery advertises.
            # Pocket ID uses the client id as the audience, hence the same
            # value twice.
            {
              issuer = self.lib.pocketIdUrl;
              audience = pocketIdAudience;
              client_id = pocketIdAudience;
              jwks_url = "${self.lib.pocketIdUrl}/.well-known/jwks.json";
              allowed_groups = [];
            }
          ];
        };

        puller = {
          enable = true;
          listen = "0.0.0.0:${toString pullerPort}";
          metricsListen = "0.0.0.0:${toString pullerMetricsPort}";
          # Its own key, limited to GetObject on the bucket: the Puller only
          # presigns GETs, so this public-facing process cannot write or
          # delete cache objects.
          s3.credentialsFile = config.sops.templates."garret-puller-s3.env".path;
        };
      };

      caddy = {
        globalConfig = ''
          servers {
            protocols h1 h2
          }
        '';
        enable = true;
        # appsec is not available here, and clients legitimately fetch in
        # high-volume bursts. garret closes a connection idle for 30 s, so
        # Caddy must drop its pooled upstream connections first or reuse one
        # mid-close (502). lb_try_duration holds requests while a switch
        # restarts garret; without it CI's downloads get a 502 and give up.
        virtualHosts.${hostname}.extraConfig = ''
          reverse_proxy 127.0.0.1:${toString pullerPort} {
            lb_try_duration 15s
            transport http {
              keepalive 20s
            }
          }
        '';
        virtualHosts.${pushHostname}.extraConfig = ''
          reverse_proxy 127.0.0.1:${toString pusherPort} {
            lb_try_duration 15s
            transport http {
              keepalive 20s
              read_timeout 15m
              write_timeout 15m
              response_header_timeout 15m
            }
          }
        '';
      };
    };

    systemd = {
      # The Pusher creates a missing database, and its startup orphan sweep
      # then deletes every bucket object older than 24 h. A missing index
      # must leave garret stopped until the operator restores one or creates
      # an empty one on purpose (docs/runbooks/garret.md).
      services = let
        indexPresent = {ConditionPathExists = config.services.garret.pusher.dbPath;};
      in {
        # garret's sizing rule: 2 x maxInFlightBytes plus a decoder window and
        # preamble per concurrent upload, plus headroom.
        garret-pusher = {
          unitConfig = indexPresent;
          serviceConfig.MemoryMax = "960M";
          # Without fixed thresholds glibc keeps some 200 MiB of freed part buffers after each push.
          environment = {
            MALLOC_MMAP_THRESHOLD_ = "131072";
            MALLOC_TRIM_THRESHOLD_ = "131072";
          };
        };
        garret-puller = {
          unitConfig = indexPresent;
          serviceConfig.MemoryMax = "192M";
        };
        # Ordering only: a backup must never start a Pusher stopped for a restore.
        restic-backups-garret.after = ["garret-pusher.service"];
      };
    };

    environment.systemPackages = [garretAdmin];

    backups.jobs.garret = {
      # The root disk holds the only live index, so the interval is the pushes a lost node forgets.
      schedule = {
        onCalendar = "00/6:00";
        randomizedDelaySec = "15m";
      };
      # An online copy, so the backup never stops the cache. The Pusher never
      # overwrites a file, hence the rm. The Pusher is Type=notify and signals
      # ready only once the admin socket exists, so ordering after its unit
      # is enough.
      pauseUnits = [];
      prepareCommand = let
        socket = config.services.garret.pusher.adminSocketPath;
      in ''
        rm -f ${backupFile}
        ${lib.getExe' garretAdmin "garret-admin"} --socket ${socket} backup ${backupFile}
      '';
    };

    sops = {
      secrets = {
        "garret/s3-access-key-id" = {inherit sopsFile;};
        "garret/s3-secret-access-key" = {inherit sopsFile;};
        "garret/puller-s3-access-key-id" = {inherit sopsFile;};
        "garret/puller-s3-secret-access-key" = {inherit sopsFile;};
        "garret/signing-key" = {
          inherit sopsFile;
          owner = "garret";
          restartUnits = ["garret-pusher.service"];
        };
      };

      templates."garret-s3.env" = {
        restartUnits = ["garret-pusher.service"];
        content = ''
          AWS_ACCESS_KEY_ID=${config.sops.placeholder."garret/s3-access-key-id"}
          AWS_SECRET_ACCESS_KEY=${config.sops.placeholder."garret/s3-secret-access-key"}
        '';
      };
      templates."garret-puller-s3.env" = {
        restartUnits = ["garret-puller.service"];
        content = ''
          AWS_ACCESS_KEY_ID=${config.sops.placeholder."garret/puller-s3-access-key-id"}
          AWS_SECRET_ACCESS_KEY=${config.sops.placeholder."garret/puller-s3-secret-access-key"}
        '';
      };
    };
  };
}
