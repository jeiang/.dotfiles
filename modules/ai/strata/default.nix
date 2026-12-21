{self, ...}: let
  port = 8095;
  modelName = "nemochonk-nano-95b-a7b";
  stateDir = "/var/lib/strata";
  weights = "${stateDir}/weights";
  # 131072 covers the cases this box is asked for; KV is priced per token, so raising it costs RAM first.
  maxContext = 131072;
  hf = self.lib.huggingface "strata-engine/NemoChonk-Nano-95B-A7B-Preview-Strata" "d0bfcb0caf0f74feb6537c84bc82a1efff98fb36";
  # Ultra is 47.22 GiB against 16 GiB of card: the engine keeps the hot experts in VRAM and the rest in RAM.
  pack = hf "NemoChonk-Nano-95B-A7B-Ultra.strata" "ee07f145f15acf958082bae3028c328d13b88d1acc2140597dc1cffc2c84eb1c";
in {
  flake.lib = {
    strataPort = port;
    strataModelName = modelName;
  };

  nixos.modules.workstation = {
    lib,
    pkgs,
    ...
  }: let
    strata = self.packages.${pkgs.stdenv.hostPlatform.system}.strata-nemochonk;

    fetch = pkgs.writeShellApplication {
      name = "strata-fetch";
      runtimeInputs = [pkgs.curl pkgs.coreutils];
      text =
        ''
          mkdir -p "${weights}"
        ''
        + self.lib.fetchWeights weights pack;
    };
  in {
    users.groups.strata = {};
    users.users.strata = {
      isSystemUser = true;
      group = "strata";
    };

    persistence.directories = [
      {
        directory = stateDir;
        user = "strata";
        group = "strata";
        mode = "0750";
      }
    ];

    monitoredUnits = ["strata.service"];

    systemd.services = {
      strata-fetch = {
        description = "Fetch the NemoChonk-Nano-95B-A7B pack for Strata";
        after = ["network-online.target"];
        wants = ["network-online.target"];
        unitConfig.ConditionPathExists = ["|!${weights}/${pack.file}"];
        serviceConfig = {
          Type = "oneshot";
          User = "strata";
          Group = "strata";
          UMask = "0027";
          ExecStart = lib.getExe fetch;
          TimeoutStartSec = 0;
          PrivateTmp = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ReadWritePaths = [stateDir];
          NoNewPrivileges = true;
        };
      };

      strata = {
        description = "Strata serving NemoChonk-Nano-95B-A7B";
        after = ["strata-fetch.service"];
        requires = ["strata-fetch.service"];
        wantedBy = ["multi-user.target"];
        serviceConfig = {
          ExecStart = lib.escapeShellArgs [
            (lib.getExe strata)
            "--model"
            "${weights}/${pack.file}"
            "--host"
            "127.0.0.1"
            "--port"
            (toString port)
            "--served-model-name"
            modelName
            "--ctx"
            (toString maxContext)
          ];
          User = "strata";
          Group = "strata";
          SupplementaryGroups = ["video" "render"];
          Restart = "on-failure";
          RestartSec = 5;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ReadWritePaths = [stateDir];
          PrivateTmp = true;
          ProtectKernelModules = true;
          ProtectKernelLogs = true;
          ProtectClock = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
        };
      };
    };
  };
}
