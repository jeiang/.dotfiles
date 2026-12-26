{
  self,
  inputs,
  ...
}: {
  # In the home directory: the agent of Secretive, and the public half of its key, which cannot leave zakkart's Secure Enclave.
  flake.lib.sshAgentSocket = "Library/Containers/com.maxgoedjen.Secretive.SecretAgent/Data/socket.ssh";
  flake.lib.sshAgentKey = "ecdsa-sha2-nistp384 AAAAE2VjZHNhLXNoYTItbmlzdHAzODQAAAAIbmlzdHAzODQAAABhBCOHtsj036h7pADDD40WVc1LA1YZKZ3UJMFexZXmR8uYZJi1hQC4h5XCi5lJ/Yjk6/oIkU+JU4PsxS6EdH+JDhpkszQn8rbksubk9QDlZ9OTycloJE1TILVE/09OhDtYow== zakkart";

  nixos.modules.workstation = {
    persistence.data.directories = [".local/share/fish" ".local/share/zoxide" ".config/fish"];
    backups.persist.homePaths = [".local/share/fish"];
  };

  perSystem = {
    pkgs,
    lib,
    self',
    ...
  }: let
    fishConf =
      pkgs.writeText "fishy-fishy"
      # fish
      ''
        function fish_greeting
          ${lib.optionalString (!pkgs.stdenv.hostPlatform.isDarwin) "nitch"}
        end
        ${lib.optionalString pkgs.stdenv.hostPlatform.isDarwin ''

          set -gx SSH_AUTH_SOCK $HOME/${self.lib.sshAgentSocket}

          # macOS login shells start from path_helper's PATH, and this fish is deliberately not programs.fish (which normally injects the nix profile paths).
          fish_add_path --global --move --path $HOME/.nix-profile/bin /etc/profiles/per-user/$USER/bin /run/current-system/sw/bin /nix/var/nix/profiles/default/bin
          # The same profiles' fish completions, ahead of the man-page generated_completions entry that fish puts last.
          set fish_complete_path $fish_complete_path[1..-2] {$HOME/.nix-profile,/etc/profiles/per-user/$USER,/run/current-system/sw,/nix/var/nix/profiles/default}/share/fish/vendor_completions.d $fish_complete_path[-1]
          # Homebrew's shellenv is never sourced either; keep it behind the nix paths.
          fish_add_path --global --append --path /opt/homebrew/bin /opt/homebrew/sbin

          # DIRENV_CONFIG only reaches shells sourcing nix-darwin's set-environment, which this wrapped fish never does; without it direnv skips the nix-direnv loader.
          set -gx DIRENV_CONFIG /etc/direnv
        ''}
        status is-interactive; and begin
          # gpg's curses pinentry needs the terminal; NixOS only exports this through programs.fish, which this fish does not use.
          set -gx GPG_TTY (tty)

          # Tells Rex that a command of 10 seconds or more is done or failed (OSC 7501), so it can mark the tab and notify.
          function __rex_command_done --on-event fish_postexec
              set -l code $status
              # 130 is the user's own Ctrl-C.
              set -q REX_BLOCK; and test "$CMD_DURATION" -ge 10000; and test $code -ne 130; or return
              set -l state done
              test $code -ne 0; and set state error
              set -l line (string replace -ra '[[:cntrl:]]+' ' ' -- "$argv[1]" | string sub -l 200)
              printf '\e]7501;state=%s:msg=%s\e\\' $state (printf %s "$line" | base64 | string join "")
          end

          zoxide init fish --cmd cd | source
          fzf --fish | source
          atuin init fish | source
          if test "$TERM" != dumb
              starship init fish | source
              function starship_transient_prompt_func
                  starship module character $argv
              end
              enable_transience
          end

          command -q direnv; and direnv hook fish | source

          alias eza 'eza --icons auto --git'
          alias l 'eza -alhgF always'
          alias la 'eza -a'
          alias ll 'eza -l'
          alias lla 'eza -la'
          alias ls eza
          alias lt 'eza --tree'
          alias mv 'mv -i'
          # Only what the user types: scripts and agents read plain diffs. Legion has no difft.
          command -q difft; and alias git 'git -c diff.external=difft'
        end
      '';
  in {
    packages.fish =
      inputs.wrapper-modules.lib.wrapPackage
      {
        inherit pkgs;
        package = pkgs.fish;
        runtimePkgs = with pkgs;
          [
            self'.packages.starship
            self'.packages.atuin
            eza
            fzf
            jq
            zoxide
          ]
          # nitch is Linux-only in the pinned nixpkgs.
          ++ lib.optional (!pkgs.stdenv.hostPlatform.isDarwin) nitch;
        flags = {
          "-C" = "source ${fishConf}";
        };
      };
  };
}
