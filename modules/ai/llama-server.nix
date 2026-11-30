{self, ...}: let
  embeddinggemma = self.lib.huggingface "ggml-org/embeddinggemma-2-GGUF" "bfcd298762cc34d0357ece5ebdd31791a3a374d8";
  d1 = self.lib.huggingface "LiquidAI/d1-2B-GGUF" "4a181094d1b6addfaa3a0956f78e7ab2aa406a0c";
in {
  flake.lib = {
    huggingface = repo: rev: path: sha256: {
      file = baseNameOf path;
      url = "https://huggingface.co/${repo}/resolve/${rev}/${path}";
      inherit sha256;
    };

    # Shell that downloads a `huggingface` file into dir (a path or shell
    # expression) unless it is there, keeping it only if the checksum matches;
    # needs curl and coreutils.
    fetchWeights = dir: model: ''
      if [ ! -e "${dir}/${model.file}" ]; then
        echo "downloading ${model.file}" >&2
        tmp="${dir}/.${model.file}.part"
        curl --fail --location --retry 3 --retry-delay 5 --continue-at - -o "$tmp" "${model.url}"
        if ! printf '%s  %s\n' "${model.sha256}" "$tmp" | sha256sum --check --status; then
          rm -f "$tmp"
          echo "checksum mismatch for ${model.file}" >&2
          exit 1
        fi
        mv "$tmp" "${dir}/${model.file}"
      fi
    '';

    llamaModels = {
      embeddinggemma = embeddinggemma "embeddinggemma-2-Q8_0.gguf" "2188ac1deca4b77dffefd603c2776a9d76d9d74ec01841392982ebb840b09135";
      d1 = d1 "d1-2B-Q8_0.gguf" "073313d92b53b0ac8193db6e906cb3c78a98183d244b15b7b8f5426115c6738c";
    };

    # A set of llama-server units `<name>-<server>`, plus the `<name>-models-fetch`
    # unit they require, all running as the system user `name` with weights under
    # /var/lib/<name>. Each server is {description, model, port, args}.
    llamaServer = {
      lib,
      pkgs,
      name,
      modelsDir,
      servers,
    }: let
      llama = pkgs.llama-cpp-vulkan;
      fetchName = "${name}-models-fetch";
      models = map (server: server.model) (lib.attrValues servers);

      modelsFetch = pkgs.writeShellApplication {
        name = fetchName;
        runtimeInputs = [pkgs.curl pkgs.coreutils];
        text =
          ''
            mkdir -p "${modelsDir}"
          ''
          + lib.concatMapStrings (self.lib.fetchWeights modelsDir) models;
      };

      service = unit: {
        description,
        model,
        port,
        args,
      }: {
        inherit description;
        after = ["${fetchName}.service"];
        requires = ["${fetchName}.service"];
        wantedBy = ["multi-user.target"];
        environment.XDG_CACHE_HOME = "/var/cache/${unit}";
        serviceConfig = {
          ExecStart = lib.escapeShellArgs ([
              "${llama}/bin/llama-server"
              "--model"
              "${modelsDir}/${model.file}"
              "--host"
              "127.0.0.1"
              "--port"
              (toString port)
              "--n-gpu-layers"
              "99"
              "--parallel"
              "1"
            ]
            ++ args);
          User = name;
          Group = name;
          SupplementaryGroups = ["video" "render"];
          CacheDirectory = unit;
          Restart = "on-failure";
          RestartSec = 5;
          NoNewPrivileges = true;
          ProtectSystem = "strict";
          ProtectHome = true;
          ReadOnlyPaths = [modelsDir];
          PrivateTmp = true;
          ProtectKernelModules = true;
          ProtectKernelLogs = true;
          ProtectClock = true;
          RestrictSUIDSGID = true;
          LockPersonality = true;
        };
      };
    in {
      units = map (server: "${name}-${server}.service") (lib.attrNames servers);
      services =
        {
          ${fetchName} = {
            description = "Fetch the ${name} model weights";
            after = ["network-online.target"];
            wants = ["network-online.target"];
            unitConfig.ConditionPathExists = map (model: "|!${modelsDir}/${model.file}") models;
            serviceConfig = {
              Type = "oneshot";
              User = name;
              Group = name;
              StateDirectory = name;
              StateDirectoryMode = "0750";
              UMask = "0027";
              ExecStart = lib.getExe modelsFetch;
              TimeoutStartSec = 0;
              PrivateTmp = true;
              ProtectSystem = "strict";
              ProtectHome = true;
              NoNewPrivileges = true;
            };
          };
        }
        // lib.mapAttrs' (server: spec: let
          unit = "${name}-${server}";
        in
          lib.nameValuePair unit (service unit spec))
        servers;
    };
  };
}
