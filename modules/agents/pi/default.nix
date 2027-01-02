{
  self,
  inputs,
  lib,
  ...
}: let
  home = self.lib.piHome;
  json = pkgs: name: value: (pkgs.formats.json {}).generate name value;

  # `enabled` is the review of each run and plan, off until `/check on` in a session; questions and
  # change reviews always work. The first model is also the checker agent's in pi-extensions.
  check = {
    enabled = false;
    models = ["anthropic/claude-opus-5-5:medium" "anthropic/claude-fable-5-2:medium" "opencode-go/deepseek-v4.1-flash:max"];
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

  # RouterPlus Pass counts usage at DeepSeek's peak list price; /login routerplus stores the key.
  models = {
    "$schema" = "https://pi.dev/schemas/models.schema.json";
    providers.routerplus = {
      name = "RouterPlus";
      baseUrl = "https://api.routerplus.com/v1";
      api = "openai-completions";
      models = [
        {
          id = "deepseek/deepseek-v4.1-flash-1214";
          name = "DeepSeek V4.1 Flash 1214";
          input = ["text" "image"];
          reasoning = true;
          thinkingLevelMap = {
            off = null;
            minimal = null;
            low = "low";
            medium = null;
            high = "high";
            xhigh = null;
            max = "max";
          };
          cost = {
            input = 0.3;
            output = 1.2;
            cacheRead = 0.006;
            cacheWrite = 0;
          };
          contextWindow = 1000000;
          maxTokens = 384000;
          compat = {
            supportsStore = false;
            supportsDeveloperRole = false;
            maxTokensField = "max_tokens";
            requiresReasoningContentOnAssistantMessages = true;
          };
        }
      ];
    };
  };

  # pi rewrites settings.json when a session changes a setting, so it is a copy.
  settings = pkgs: {
    defaultProvider = "opencode-go";
    defaultModel = "deepseek-v4.1-flash";
    # /model opens on these; Tab there shows every model.
    enabledModels = [
      "anthropic/claude-opus-5-6"
      "anthropic/claude-opus-5-5"
      "anthropic/claude-sonnet-5-6"
      "anthropic/claude-sonnet-5-5"
      "anthropic/claude-haiku-5-5"
      "anthropic/claude-fable-5-2"
      "google/gemini-4-carbon"
      "google/gemini-4-neon"
      "google/gemini-helium"
      "opencode-go/*-free"
      "opencode-go/glm-5.4"
      "opencode-go/kimi-k3.1-pro"
      "opencode-go/deepseek*"
      "routerplus/deepseek/deepseek-v4.1-flash-1214"
    ];
    # DeepSeek V4.1 Flash's thinkingLevelMap offers low, high, and max only.
    modelThinkingLevels."opencode-go/deepseek-v4.1-flash" = "max";
    modelThinkingLevels."routerplus/deepseek/deepseek-v4.1-flash-1214" = "max";
    # pi's own bash stays off; scripts run commands with run(). pi starts grep inactive.
    defaultTools = ["-bash" "+codemode" "+grep"];
    # The codemode extension in pi-extensions wraps the built-in one.
    extensions = ["-builtin:codemode"];
    # Set the silent-provider idle timeout to two minutes.
    httpIdleTimeoutMs = 120000;
    notices.cacheMisses = true;
    # only: the model sees codemode plus model-only tools (check); every other tool is called from scripts.
    # The budget lists every callable tool (about 10k tokens); unlisted ones lose their guidelines.
    codemode = {
      mode = "only";
      inlineBudget = 12000;
    };
    # pi compacts mid-run at the window minus the reserve: 400k on these 1M models. Without one it
    # waits for pi's 16k default and compacts at 98.4%.
    compaction.modelOverrides = lib.genAttrs [
      "anthropic/claude-opus-5-6"
      "anthropic/claude-opus-5-5"
      "anthropic/claude-sonnet-5-6"
      "anthropic/claude-sonnet-5-5"
      "anthropic/claude-haiku-5-5"
      "anthropic/claude-fable-5-2"
      "opencode-go/deepseek-v4.1-flash"
      "routerplus/deepseek/deepseek-v4.1-flash-1214"
    ] (_: {reserveTokens = 600000;});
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
        swift = {
          # The nixpkgs build does not know the iOS SDK; the Xcode toolchain's server does.
          command = "xcrun";
          args = ["sourcekit-lsp"];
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
  ownExtensions = ["appearance" "awake" "base" "browser" "check" "codemode" "exec" "fast" "files" "footer" "github" "guards" "hints" "history" "images" "lint" "loadout" "lsp" "mac-apps" "nix" "papercuts" "pause" "plan" "questionnaire" "recap" "retry" "runlog" "scratch" "server-compaction" "session-memory" "session-name" "sessions" "skill-mentions" "subagent" "triage" "turn-time" "usage" "worktree"];

  # Kept out of the model's tool list; scripts still call them.
  loadout.hidden = [
    "web_search"
    "source_check"
    "fetch_content"
    "get_search_content"
  ];
in {
  darwin.modules.workstation = {pkgs, ...}: let
    inherit (pkgs.stdenv.hostPlatform) system;
    piExtensions = inputs.pi-extensions.packages.${system}.default;
    extensions =
      lib.genAttrs ownExtensions (name: "${piExtensions}/extensions/${name}")
      // {
        pi-web-access = "${piExtensions}/node_modules/pi-web-access";
        pi-context-view = "${piExtensions}/node_modules/pi-context-view";
      };
    # The instructions, agents, pi's own skills, prompt templates, and themes live with the extensions they describe.
    own = kind: target:
      lib.mapAttrs' (name: _: lib.nameValuePair "${home}/${target}/${name}" {source = "${piExtensions}/${kind}/${name}";})
      (builtins.readDir "${inputs.pi-extensions}/${kind}");
  in {
    environment.systemPackages = [self.packages.${system}.pi inputs.pi-extensions.packages.${system}.terminal-browser];

    hjem.users.${self.lib.facts.userName}.files =
      {
        "${home}/settings.json" = {
          source = json pkgs "pi-settings.json" (settings pkgs);
          type = "copy";
          permissions = "0600";
        };
        "${home}/models.json".source = json pkgs "pi-models.json" models;
        "${home}/check.json".source = json pkgs "check.json" check;
        # Answers the guards' clear cases. OpenCode's workspace settings must allow the model, else every case asks.
        "${home}/guards.json".source = json pkgs "guards.json" {judge = "opencode-go/jev-1.16";};
        # The models a session goes on with at a usage limit, best first.
        "${home}/retry.json".source = json pkgs "retry.json" {fallback = ["google/gemini-4-carbon" "opencode-go/glm-5.4"];};
        "${home}/loadout.json".source = json pkgs "loadout.json" loadout;
        "${home}/subagent.json".source = json pkgs "subagent.json" {maxConcurrent = 6;};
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
      // own "themes" "themes"
      # pi reads templates from prompts/, which in pi-extensions holds AGENTS.md.
      // own "templates" "prompts";
  };
}
