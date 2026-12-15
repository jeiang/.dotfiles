{
  self,
  inputs,
  lib,
  ...
}: let
  home = self.lib.agentHomes.pi;
  json = pkgs: name: value: (pkgs.formats.json {}).generate name value;

  # `enabled` is the review of each run and plan, off until `/check on` in a session; questions and
  # change reviews always work. The first model is also the checker agent's in pi-extensions.
  check = {
    enabled = false;
    models = ["anthropic/claude-opus-5-5:medium" "anthropic/claude-fable-5-2:medium" "mistral/deepseek-v4-1-flash-1017:max"];
  };

  # qwengine on artemis; zakkart reaches it through `ssh -L 8095:127.0.0.1:8095 artemis.jeiang.vpn`.
  models.providers.qwengine = {
    name = "qwengine (artemis)";
    baseUrl = "http://127.0.0.1:${toString self.lib.qwenginePort}/v1";
    api = "openai-completions";
    # qwengine needs no key; pi lists a provider only once it has one.
    apiKey = "qwengine";
    compat = {
      supportsStore = false;
      supportsReasoningEffort = true;
      thinkingFormat = "openai";
      maxTokensField = "max_tokens";
      # Folding a later prompt or tool change into the first message would re-prefill the whole session.
      supportsMidConvoSystemMessages = true;
    };
    models = [
      {
        id = "qwengine";
        name = "Qwen4 35B A3B";
        reasoning = true;
        # The server reasons at off, low, high, or xhigh; minimal and medium send the level it treats them as.
        thinkingLevelMap = {
          off = "off";
          minimal = "low";
          low = "low";
          medium = "high";
          high = "high";
          xhigh = "xhigh";
        };
        input = ["text"];
        contextWindow = 524288;
        # The server refuses a larger max_tokens.
        maxTokens = 8192;
        cost = {
          input = 0;
          output = 0;
          cacheRead = 0;
          cacheWrite = 0;
        };
      }
    ];
  };

  language = languageId: extensions: {inherit languageId extensions;};
  # A catalog server runs under pi-devshell-exec: inside the devshell of its root (a worktree's own)
  # and, when that lacks the command, from nixpkgs. The lsp extension starts a server on the first file
  # of its language, so an unused entry costs nothing and the pi closure carries none of them.
  fromNix = attr: command: args: {
    command = "pi-devshell-exec";
    args = [command] ++ args;
    environment.PI_LSP_NIX = attr;
  };

  # pi rewrites settings.json when a session changes a setting, so it is a copy.
  settings = pkgs: {
    defaultProvider = "mistral";
    defaultModel = "deepseek-v4-1-flash-1017";
    # /model opens on these; Tab there shows every model.
    enabledModels = [
      "anthropic/claude-opus-5-5"
      "anthropic/claude-sonnet-5-5"
      "anthropic/claude-haiku-5-5"
      "anthropic/claude-fable-5-2"
      "mistral/deepseek-v4-1-flash-1017"
      "mistral/mistral-large-4"
      "mistral/zai-glm-5-3"
      "google/*"
      "qwengine/qwengine"
    ];
    # DeepSeek's thinkingLevelMap offers off, low, high, and max only.
    modelThinkingLevels."mistral/deepseek-v4-1-flash-1017" = "max";
    # pi's own bash stays off; scripts run commands with run(). pi starts grep inactive.
    defaultTools = ["-bash" "+codemode" "+grep"];
    # The codemode extension in pi-extensions wraps the built-in one.
    extensions = ["-builtin:codemode"];
    # pi waits five minutes on a silent provider by default; two retries a stalled request sooner.
    httpIdleTimeoutMs = 120000;
    # only: the model sees codemode plus model-only tools (check); every other tool is called from scripts.
    # The budget lists every callable tool (about 10k tokens); unlisted ones lose their guidelines.
    codemode = {
      mode = "only";
      inlineBudget = 12000;
    };
    # pi compacts mid-run at the window minus the reserve: 700k on these 1M models. Without one it
    # waits for pi's 16k default and compacts at 98.4%.
    compaction.modelOverrides = lib.genAttrs [
      "anthropic/claude-opus-5-5"
      "anthropic/claude-sonnet-5-5"
      "anthropic/claude-haiku-5-5"
      "anthropic/claude-fable-5-2"
      "mistral/deepseek-v4-1-flash-1017"
      "mistral/mistral-large-4"
      "mistral/zai-glm-5-3"
    ] (_: {reserveTokens = 300000;});
    lsp = {
      # The first start of a catalog server can fetch it from the binary cache.
      timeouts.initializeMs = 180000;
      # Rules a pure flake evaluation breaks, reported with the diagnostics after a .nix edit.
      astGrep = {
        command = lib.getExe pkgs.ast-grep;
        rules = ["${./nix-rules.yml}"];
      };
      # The lsp extension ships no server catalog. nixd, yaml, and bash are on the wrapper's PATH: almost every session uses them.
      servers = {
        rust =
          fromNix "rust-analyzer" "rust-analyzer" []
          // {
            rootMarkers = ["Cargo.toml"];
            languages = [(language "rust" [".rs"])];
          };
        zig =
          fromNix "zls" "zls" []
          // {
            rootMarkers = ["build.zig"];
            languages = [(language "zig" [".zig" ".zon"])];
          };
        go =
          fromNix "gopls" "gopls" []
          // {
            rootMarkers = ["go.mod"];
            languages = [(language "go" [".go"])];
          };
        typescript =
          fromNix "typescript-language-server" "typescript-language-server" ["--stdio"]
          // {
            rootMarkers = ["tsconfig.json" "package.json"];
            languages = [
              (language "typescript" [".ts" ".mts" ".cts"])
              (language "typescriptreact" [".tsx"])
              (language "javascript" [".js" ".mjs" ".cjs"])
              (language "javascriptreact" [".jsx"])
            ];
          };
        clangd =
          fromNix "clang-tools" "clangd" []
          // {
            rootMarkers = ["compile_commands.json" "CMakeLists.txt"];
            languages = [
              (language "c" [".c" ".h"])
              (language "cpp" [".cc" ".cpp" ".cxx" ".hh" ".hpp" ".hxx"])
            ];
          };
        kotlin =
          fromNix "kotlin-language-server" "kotlin-language-server" []
          // {
            rootMarkers = ["settings.gradle.kts" "build.gradle.kts"];
            languages = [(language "kotlin" [".kt" ".kts"])];
          };
        swift =
          (
            # The nixpkgs build does not know the iOS SDK; the Xcode toolchain's server does.
            if pkgs.stdenv.hostPlatform.isDarwin
            then {
              command = "xcrun";
              args = ["sourcekit-lsp"];
            }
            else fromNix "sourcekit-lsp" "sourcekit-lsp" []
          )
          // {
            rootMarkers = ["Package.swift"];
            languages = [(language "swift" [".swift"])];
          };
        python =
          fromNix "basedpyright" "basedpyright-langserver" ["--stdio"]
          // {
            rootMarkers = ["pyproject.toml"];
            languages = [(language "python" [".py"])];
          };
        nix = {
          command = "nixd";
          args = [];
          languages = [
            {
              extensions = [".nix"];
              languageId = "nix";
            }
          ];
        };
        yaml = {
          command = "yaml-language-server";
          args = ["--stdio"];
          languages = [
            {
              extensions = [".yaml" ".yml"];
              languageId = "yaml";
            }
          ];
        };
        bash = {
          command = "bash-language-server";
          args = ["start"];
          languages = [
            {
              extensions = [".sh" ".bash"];
              languageId = "shellscript";
            }
          ];
        };
      };
    };
  };

  # The agents in pi-extensions load their extensions by these names.
  ownExtensions = ["atel" "browser" "check" "codemode" "emphasis" "footer" "github" "goal" "guards" "hints" "images" "lint" "loadout" "lsp" "nix" "papercuts" "plan" "questionnaire" "retry" "runlog" "scratch" "server-compaction" "skill-mentions" "tool-docs" "turn-time" "usage" "workspace"];

  # Kept out of the model's tool list; scripts still call them.
  loadout.hidden = [
    "web_search"
    "source_check"
    "fetch_content"
    "get_search_content"
  ];
in {
  shared.modules.workstation = {pkgs, ...}: let
    inherit (pkgs.stdenv.hostPlatform) system;
    piExtensions = inputs.pi-extensions.packages.${system}.default;
    extensions =
      lib.genAttrs ownExtensions (name: "${piExtensions}/extensions/${name}")
      // {
        pi-web-access = "${piExtensions}/node_modules/pi-web-access";
      };
    # The instructions, agents, pi's own skills, and the prompt templates live with the extensions they describe.
    own = kind: target:
      lib.mapAttrs' (name: _: lib.nameValuePair "${home}/${target}/${name}" {source = "${piExtensions}/${kind}/${name}";})
      (builtins.readDir "${inputs.pi-extensions}/${kind}");
  in {
    # The terminal-browser skill drives the CLI directly; the browser tool uses the same package.
    environment.systemPackages = [self.packages.${system}.atel self.packages.${system}.pi inputs.pi-extensions.packages.${system}.terminal-browser];

    hjem.users.${self.lib.facts.userName}.files =
      {
        "${home}/settings.json" = {
          source = json pkgs "pi-settings.json" (settings pkgs);
          type = "copy";
          permissions = "0600";
        };
        "${home}/check.json".source = json pkgs "check.json" check;
        "${home}/models.json".source = json pkgs "models.json" models;
        "${home}/loadout.json".source = json pkgs "loadout.json" loadout;
        "${home}/subagent.json".source = json pkgs "subagent.json" {maxConcurrent = 3;};
        # pi rewrites mcp.json when /mcp changes exposure; sign in once with `pi mcp login superlogical` (Rex Beta Discord).
        "${home}/mcp.json" = {
          source = json pkgs "mcp.json" {
            mcpServers.superlogical = {
              url = "https://www.superlogical.com/rex/community-mcp";
              description = "Rex documentation, changelog, and Rex Beta Discord discussions";
            };
          };
          type = "copy";
          permissions = "0600";
        };
        "${home}/AGENTS.md".source = "${piExtensions}/prompts/AGENTS.md";
      }
      // lib.mapAttrs' (name: source: lib.nameValuePair "${home}/extensions/${name}" {inherit source;}) extensions
      // own "agents" "agents"
      // own "skills" "skills"
      # pi reads templates from prompts/, which in pi-extensions holds AGENTS.md.
      // own "templates" "prompts";
  };
}
