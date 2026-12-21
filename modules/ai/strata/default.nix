{self, ...}: let
  port = 8095;
  modelName = "nemochonk-nano-95b-a7b";
  stateDir = "/var/lib/strata";
  weights = "${stateDir}/weights";
  tokenizerInput = "${weights}/tokenizer";
  tokenizer = "${stateDir}/tokenizer";
  # 131072 covers the cases this box is asked for; KV is priced per token, so raising it costs RAM first.
  maxContext = 131072;
  hf = self.lib.huggingface "strata-engine/NemoChonk-Nano-95B-A7B-Preview-Strata" "d0bfcb0caf0f74feb6537c84bc82a1efff98fb36";
  # Ultra is 47.22 GiB against 16 GiB of card: the engine keeps the hot experts in VRAM and the rest in RAM.
  pack = hf "NemoChonk-Nano-95B-A7B-Ultra.strata" "ee07f145f15acf958082bae3028c328d13b88d1acc2140597dc1cffc2c84eb1c";
  tokenizerJson = hf "tokenizer/tokenizer.json" "d1a79d6979bfe8037c6ef5cb42812ce9e0740261cdcdcd3e42e6e0d7d81547e3";
  chatTemplate = hf "tokenizer/chat_template.jinja" "e4e23e1b23855c04f60e1b70371cf91e6d1f925e7e720b816a5df4ec5bcbf093";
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
    system = pkgs.stdenv.hostPlatform.system;
    engine = self.packages.${system}.strata-nemochonk;
    strata = self.packages.${system}.strata;

    fetch = pkgs.writeShellApplication {
      name = "strata-fetch";
      runtimeInputs = [pkgs.curl pkgs.coreutils strata];
      text =
        ''
          mkdir -p "${weights}" "${tokenizerInput}"
        ''
        + self.lib.fetchWeights weights pack
        + self.lib.fetchWeights tokenizerInput tokenizerJson
        + self.lib.fetchWeights tokenizerInput chatTemplate
        + ''
          if [ ! -e "${tokenizer}/vocab.json" ]; then
            rm -rf "${tokenizer}" "${tokenizer}.part"
            strata-nemochonk-tokenizer --dir "${tokenizerInput}" --out "${tokenizer}.part"
            mv "${tokenizer}.part" "${tokenizer}"
          fi
        '';
    };

    config = pkgs.writeText "strata.json" (builtins.toJSON {
      exe = lib.getExe engine;
      # The server adds --serve itself; these reach the engine after it.
      args = ["--model" "${weights}/${pack.file}" "--ctx" (toString maxContext)];
      cwd = "/run/strata";
      inherit tokenizer;
      model_name = modelName;
      host = "127.0.0.1";
      backend = "hip";
      open_browser = false;
    });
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
        description = "Fetch the NemoChonk-Nano-95B-A7B pack and tokenizer for Strata";
        after = ["network-online.target"];
        wants = ["network-online.target"];
        unitConfig.ConditionPathExists = [
          "|!${weights}/${pack.file}"
          "|!${tokenizerInput}/${tokenizerJson.file}"
          "|!${tokenizerInput}/${chatTemplate.file}"
          "|!${tokenizer}/vocab.json"
        ];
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
            "--config"
            config
            "--port"
            (toString port)
          ];
          User = "strata";
          Group = "strata";
          SupplementaryGroups = ["video" "render"];
          RuntimeDirectory = "strata";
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
