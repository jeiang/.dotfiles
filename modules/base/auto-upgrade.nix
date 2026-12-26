{
  self,
  lib,
  ...
}: let
  repo = "jeiang/.dotfiles";
  profile = "/nix/var/nix/profiles/system";
  hosts = lib.attrNames self.nixosConfigurations;

  # Switches to the system in $1, and goes back to the running one unless the host is healthy afterwards.
  applyScript = {
    pkgs,
    nix,
    systemd,
    healthCheck,
  }: let
    rollback = pkgs.writeShellScript "auto-upgrade-rollback" ''
      ${nix}/bin/nix-env --profile ${profile} --set "$1" && "$1/bin/switch-to-configuration" switch
    '';
  in
    pkgs.writeShellApplication {
      name = "auto-upgrade-apply";
      runtimeInputs = [nix systemd pkgs.coreutils pkgs.gnugrep];
      text = ''
        new=$1
        old=$(readlink -f /run/current-system)

        healthy() {
          SECONDS=0
          while ((SECONDS < 120)); do
            if ${healthCheck}; then
              return 0
            fi
            sleep 5
          done
          return 1
        }

        # The timer outlives this script, so a switch that kills or hangs it is still undone.
        systemd-run --quiet --collect --unit=auto-upgrade-rollback --on-active="''${AUTO_UPGRADE_ROLLBACK_AFTER:-10min}" ${rollback} "$old"

        nix-env --profile ${profile} --set "$new"
        if "$new/bin/switch-to-configuration" switch && healthy; then
          systemctl stop auto-upgrade-rollback.timer
          exit 0
        fi
        ${rollback} "$old" || true
        systemctl stop auto-upgrade-rollback.timer
        exit 1
      '';
    };

  # Sets $new to the system of commit $rev. A commit status only says when to look; the proof is CI's signature
  # over the host, the commit and the system, or else evaluating the commit here.
  resolveSystem = {
    host,
    signer,
  }: ''
    new=
    ${lib.optionalString (signer != null) ''
      signature=$(jq -r '[.statuses[] | select(.context == "signature/${host}")][0].description // empty' <<<"$status")
      # `sign` in ci.yml writes the same lines. openssl takes a message only from a regular file.
      printf '%s\n' ${host} "$rev" "$reported" >"$STATE_DIRECTORY/message"
      if openssl pkeyutl -verify -pubin -inkey ${signer} -rawin -in "$STATE_DIRECTORY/message" -sigfile <(base64 -d <<<"$signature") >&2; then
        new=$reported
      else
        echo "<4>CI's signature for $reported at $rev is missing or wrong; evaluating instead" >&2
      fi
    ''}
    if [[ -z $new ]]; then
      new=$(nix eval --option allow-import-from-derivation false --raw "github:${repo}/$rev#nixosConfigurations.${host}.config.system.build.toplevel.outPath")
    fi
    if [[ $new != "$reported" ]]; then
      echo "CI reported $reported for $rev, which evaluates to $new" >&2
      exit 1
    fi
  '';

  substituteAndApply = guard: ''
    nix build --no-link --max-jobs 0 "$new"
    ${guard}
    if ! auto-upgrade-apply "$new"; then
      echo "$new" >"$STATE_DIRECTORY/failed"
      exit 1
    fi
  '';
in {
  nixos.modules = {
    base = {
      config,
      lib,
      pkgs,
      ...
    }: let
      cfg = config.autoUpgrade;
      host = config.networking.hostName;

      apply = applyScript {
        inherit pkgs;
        inherit (cfg) healthCheck;
        nix = config.nix.package;
        systemd = config.systemd.package;
      };

      upgrade = pkgs.writeShellApplication {
        name = "auto-upgrade";
        runtimeInputs = [config.nix.package pkgs.coreutils pkgs.curl pkgs.diffutils pkgs.jq pkgs.openssl apply];
        text = ''
          status=$(curl -fsS --retry 3 --max-time 30 "https://api.github.com/repos/${repo}/commits/main/status?per_page=100")
          rev=$(jq -r .sha <<<"$status")
          reported=$(jq -r '[.statuses[] | select(.context == "system/${host}")][0].description // empty' <<<"$status")

          # CI reports a system once garret holds it. A system that waits for a reboot is the profile, not the
          # running one, and deploy-rs sets the profile to a wrapper whose files link into the system.
          if [[ -z $reported || $reported == "$(readlink -f /run/current-system)" || $reported == "$(dirname "$(readlink -f ${profile}/init)")" ]]; then
            exit 0
          fi
          if [[ $reported == "$(cat "$STATE_DIRECTORY/failed" 2>/dev/null)" ]]; then
            echo "$reported was rolled back before; waiting for a new system" >&2
            exit 1
          fi

          ${resolveSystem {
            inherit host;
            inherit (cfg) signer;
          }}
          ${substituteAndApply cfg.guard}
        '';
      };
    in {
      options.autoUpgrade = {
        healthCheck = lib.mkOption {
          type = lib.types.str;
          description = "Shell condition that holds once a new system is healthy.";
        };
        guard = lib.mkOption {
          type = lib.types.lines;
          default = "";
          description = ''
            Shell run before the switch with the new system in `$new`. A
            non-zero exit keeps the host on its system and fails the unit.
          '';
        };
        signer = lib.mkOption {
          type = lib.types.nullOr lib.types.path;
          default = null;
          description = ''
            PEM file with the public key whose signature over a system
            replaces evaluating it. Whoever holds the private key can choose
            what runs here as root.
          '';
        };
      };

      config = {
        autoUpgrade.healthCheck = ''systemctl is-active --quiet sshd.service && grep -qx "Management: Connected" <<<"$(timeout 15 ${lib.getExe config.services.netbird.clients.default.wrapper} status 2>/dev/null)"'';

        systemd.services.auto-upgrade = {
          description = "Switch to the system CI built from main";
          # A switch must not stop or restart the unit that runs it.
          restartIfChanged = false;
          unitConfig.X-StopOnRemoval = false;
          wants = ["network-online.target"];
          after = ["network-online.target"];
          # Ten minutes apart, so one bad system does not reach every host at once.
          startAt = "*:${lib.fixedWidthString 2 "0" (toString (10 * lib.lists.findFirstIndex (h: h == host) 0 hosts))}";
          # Collect earlier than Nix does by default: the evaluation peaks some 50 to 300 MiB lower for one or two CPU seconds.
          environment = {
            GC_INITIAL_HEAP_SIZE = "33554432";
            GC_FREE_SPACE_DIVISOR = "6";
          };
          serviceConfig = {
            Type = "oneshot";
            StateDirectory = "auto-upgrade";
            ExecStart = lib.getExe upgrade;
          };
        };
        monitoredUnits = ["auto-upgrade.service"];
        gaming.pauseUnits = ["auto-upgrade.timer"];
      };
    };

    # artemis has the memory to evaluate and holds the backup copies, so it accepts no key.
    # The private half is SYSTEMS_SIGNING_KEY in the GitHub environment `systems`.
    legion.autoUpgrade.signer = builtins.toFile "systems.pem" ''
      -----BEGIN PUBLIC KEY-----
      MCowBQYDK2VwAyEAmlyt6IEqkxG/DOCNljWUH9A+gvxfPS4OD8caSGxrBr0=
      -----END PUBLIC KEY-----
    '';

    impermanence = {config, ...}: {
      # Sorted, so reordering modules never reads as a persistence change.
      environment.etc.persistence-entries.text = builtins.toJSON (lib.sort (a: b: builtins.toJSON a < builtins.toJSON b) config.persistence.entries);

      # A new kernel, initrd or persistence entry needs a reboot, which stays the operator's decision.
      autoUpgrade.guard = ''
        for part in kernel initrd etc/persistence-entries; do
          if ! cmp -s "/run/booted-system/$part" "$new/$part"; then
            echo "$part differs from the booted system: deploy with --boot and reboot" >&2
            exit 1
          fi
        done
      '';
    };
  };

  perSystem = {
    pkgs,
    system,
    ...
  }: {
    checks = lib.mkIf (system == "x86_64-linux") {
      auto-upgrade = pkgs.testers.runNixOSTest {
        name = "auto-upgrade";
        nodes.machine = {
          config,
          lib,
          pkgs,
          ...
        }: let
          apply = applyScript {
            inherit pkgs;
            nix = config.nix.package;
            systemd = config.systemd.package;
            healthCheck = "test ! -e /etc/unhealthy";
          };
          fixture = pkgs.writeText "cache-fixture.nix" ''
            { good }: let
              make = name: script: builtins.derivation {
                inherit name;
                system = "${system}";
                builder = "${lib.getExe pkgs.bash}";
                args = [ "-ec" script ];
              };
              dep = make "cache-dependency" "echo dependency > \"$out\"";
            in make "cached-system" (
              "${pkgs.coreutils}/bin/mkdir -p \"$out/bin\"\n"
              + "${pkgs.coreutils}/bin/ln -s " + good + "/bin/switch-to-configuration \"$out/bin/switch-to-configuration\"\n"
              + "${pkgs.coreutils}/bin/ln -s " + good + "/init \"$out/init\"\n"
              + "echo " + dep + " > \"$out/dependency\""
            )
          '';
        in {
          # The test VM boots its kernel directly and has no disk a boot loader can go on.
          boot.loader.grub.enable = false;
          nix.settings = {
            experimental-features = ["nix-command"];
            substituters = lib.mkForce ["file:///tmp/upgrade-cache"];
            require-sigs = false;
            sandbox = false;
            narinfo-cache-negative-ttl = 0;
          };
          environment = {
            etc.system-name.text = "base";
            etc."cache-fixture.nix".source = fixture;
            systemPackages = [
              apply
              (pkgs.writeShellApplication {
                name = "test-substitute-and-apply";
                runtimeInputs = [config.nix.package pkgs.coreutils apply];
                text = ''
                  new=$1
                  export STATE_DIRECTORY=/run/test-upgrade
                  mkdir -p "$STATE_DIRECTORY"
                  ${substituteAndApply ""}
                '';
              })
              (pkgs.writeShellApplication {
                name = "test-resolve-system";
                runtimeInputs = [pkgs.coreutils pkgs.jq pkgs.openssl (pkgs.writeShellScriptBin "nix" "echo evaluated")];
                text = ''
                  rev=$1 reported=$2 status=$(</tmp/status)
                  export STATE_DIRECTORY=/tmp
                  ${resolveSystem {
                    host = "machine";
                    signer = "/tmp/ci.pub";
                  }}
                  echo "$new"
                '';
              })
              pkgs.openssl
            ];
          };
          specialisation = {
            good.configuration.environment.etc.system-name.text = lib.mkForce "good";
            bad.configuration.environment.etc = {
              system-name.text = lib.mkForce "bad";
              unhealthy.text = "";
            };
          };
        };
        testScript = ''
          machine.wait_for_unit("multi-user.target")
          base = machine.succeed("readlink -f /run/current-system").strip()

          def on(name, system, boot_profile=None):
              machine.succeed(f"grep -qx {name} /etc/system-name")
              assert machine.succeed("readlink -f /run/current-system").strip() == system
              assert machine.succeed("readlink -f ${profile}").strip() == (boot_profile or system)
              machine.fail("systemctl is-active auto-upgrade-rollback.timer")

          with subtest("an unhealthy system is rolled back"):
              machine.fail(f"auto-upgrade-apply {base}/specialisation/bad")
              on("base", base)

          with subtest("the timer rolls back when the script dies"):
              machine.succeed(f"AUTO_UPGRADE_ROLLBACK_AFTER=45s systemd-run --unit=apply -E AUTO_UPGRADE_ROLLBACK_AFTER auto-upgrade-apply {base}/specialisation/bad")
              machine.wait_until_succeeds("grep -qx bad /etc/system-name")
              machine.succeed("systemctl kill --signal=KILL apply.service")
              machine.wait_until_succeeds("grep -qx base /etc/system-name", timeout=120)
              machine.wait_until_fails("systemctl is-active auto-upgrade-rollback.timer auto-upgrade-rollback.service")
              on("base", base)

          with subtest("an incomplete cache keeps the running system and boot profile"):
              good = machine.succeed(f"readlink -f {base}/specialisation/good").strip()
              new = machine.succeed(f"nix build --no-link --print-out-paths -f /etc/cache-fixture.nix --argstr good {good}").strip()
              dep = machine.succeed(f"cat {new}/dependency").strip()
              cache = "/tmp/upgrade-cache"
              machine.succeed(f"nix copy --to file://{cache} {new}")
              machine.succeed(f"nix-store --delete {new} {dep}")
              narinfo = machine.succeed(f"cat {cache}/{dep.split('/')[-1].split('-')[0]}.narinfo")
              nar = next(line.split()[1] for line in narinfo.splitlines() if line.startswith("URL: "))
              machine.succeed(f"mv {cache}/{nar} /tmp/dependency.nar")
              machine.fail(f"test-substitute-and-apply {new}")
              machine.fail(f"nix path-info {dep}")
              machine.fail("test -e /run/test-upgrade/failed")
              on("base", base)

          with subtest("adding the missing dependency lets the same system activate"):
              machine.succeed(f"mv /tmp/dependency.nar {cache}/{nar}")
              machine.succeed(f"test-substitute-and-apply {new}")
              on("good", good, new)

          with subtest("only CI's signature over this host, commit and system replaces the evaluation"):
              machine.succeed("for k in ci other; do openssl genpkey -algorithm ed25519 -out /tmp/$k; openssl pkey -in /tmp/$k -pubout -out /tmp/$k.pub; done")

              def report(signature):
                  machine.succeed(f"""echo '{{"statuses": [{{"context": "signature/machine", "description": "{signature}"}}]}}' >/tmp/status""")

              def sign(key="ci", host="machine", rev="head", system="signed"):
                  machine.succeed(f"printf '%s\\n' {host} {rev} {system} >/tmp/claim")
                  report(machine.succeed(f"openssl pkeyutl -sign -rawin -inkey /tmp/{key} -in /tmp/claim | base64 --wrap=0"))

              sign()
              assert machine.succeed("test-resolve-system head signed") == "signed\n"
              for wrong in ({"key": "other"}, {"host": "vida"}, {"rev": "old"}, {"system": "older"}):
                  sign(**wrong)
                  machine.fail("test-resolve-system head signed")
              for missing in ("", "?"):
                  report(missing)
                  machine.fail("test-resolve-system head signed")
                  machine.succeed("test-resolve-system head evaluated")
        '';
      };
    };
  };
}
