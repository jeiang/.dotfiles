{
  # A copy of every repository the operator owns on GitHub, forks included, with its issues, on artemis's backup drive.
  nixos.modules.artemis = {
    config,
    lib,
    pkgs,
    ...
  }: let
    drive = "/mnt/Mumei";
    root = "${drive}/GitHub";

    mirror = pkgs.writeShellApplication {
      name = "github-mirror";
      runtimeInputs = [pkgs.gh pkgs.git];
      text = ''
        GH_TOKEN=$(< "$CREDENTIALS_DIRECTORY/token")
        export GH_TOKEN
        cd ${root}

        repositories=$(gh api --paginate 'user/repos?affiliation=owner&per_page=100' --jq '.[] | "\(.full_name) \(.private)"')
        # A token limited to public repositories lists no private one, and their mirrors would go stale without an error.
        [[ $repositories == *" true"* ]] || {
          echo "the token lists no private repository" >&2
          exit 1
        }

        # GitHub answers a call with a 502 now and then, and one such answer would fail the run.
        save() {
          for attempt in 1 2 3; do
            error=$(gh api --paginate "repos/$1" --jq '.[]' 2>&1 >"$2.tmp") && mv "$2.tmp" "$2" && return
            echo "$1: $error" >&2
            # Any other answer, such as a missing permission, stays the same on a second try.
            [[ $error == *"(HTTP 5"* && $attempt != 3 ]] || return 1
            sleep 30
          done
        }

        failed=0
        while read -r repository _; do
          if [ -d "$repository.git" ]; then
            git --git-dir "$repository.git" fetch --quiet --prune || failed=1
          else
            git clone --quiet --mirror "https://github.com/$repository.git" "$repository.git" || failed=1
          fi
          # GitHub lists pull requests among the issues, and one list holds the comments on both.
          save "$repository/issues?state=all&per_page=100" "$repository.issues.jsonl" || failed=1
          save "$repository/issues/comments?per_page=100" "$repository.comments.jsonl" || failed=1
        done <<<"$repositories"
        exit "$failed"
      '';
    };
  in {
    sops.secrets."github-mirror/token".sopsFile = ./secrets.yaml;

    users.groups.github-mirror = {};
    users.users.github-mirror = {
      isSystemUser = true;
      group = "github-mirror";
    };

    systemd.services.github-mirror = {
      description = "Mirror of the operator's GitHub repositories";
      after = ["network-online.target"];
      wants = ["network-online.target"];
      startAt = "daily";
      # For what the script does not retry itself: the repository list and git.
      startLimitIntervalSec = 6 * 60 * 60;
      startLimitBurst = 3;
      # git asks gh for the token, so it reaches neither a command line nor a mirror's configuration.
      environment = {
        GIT_CONFIG_COUNT = "1";
        GIT_CONFIG_KEY_0 = "credential.helper";
        GIT_CONFIG_VALUE_0 = "!gh auth git-credential";
      };
      serviceConfig = {
        Type = "oneshot";
        User = "github-mirror";
        LoadCredential = "token:${config.sops.secrets."github-mirror/token".path}";
        # The drive is not always attached, and without it the directory is on the root that every boot wipes.
        ExecStartPre = [
          "${pkgs.util-linux}/bin/mountpoint --quiet ${drive}"
          "+${pkgs.coreutils}/bin/install -d -o github-mirror -g github-mirror -m 0750 ${root}"
        ];
        ExecStart = lib.getExe mirror;
        Restart = "on-failure";
        RestartSec = "10min";
      };
    };
    monitoredUnits = ["github-mirror.service"];
  };
}
