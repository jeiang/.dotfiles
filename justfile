default:
  @just --list

# Format all files
fmt:
  nix fmt
  statix fix
  statix check

# Check for nix errors
check extraArgs="":
  nix flake check --keep-going {{extraArgs}}

# Same checks as `just check`, built in parallel; skips what the substituters already have
fast-check extraArgs="":
  nix-fast-build --flake '.#checks' --skip-cached --no-nom {{extraArgs}}

# Show each pin's drift from upstream without writing the lock
pins-look:
  tack look

# Move every unfrozen pin outside the heavy group to its upstream head and write .tack/pins.lock.json
pins:
  tack update --exclude heavy

# Move the heavy group (nixpkgs, nix-darwin, nix-cachyos-kernel); run `just prepush` after
pins-heavy:
  tack update heavy

# Check that each locked commit is signed by a signer its pin lists
pins-verify:
  tack verify

# Move the netbird pin to a release and rewrite its hashes; run on zakkart, which builds the UI whose pnpm hash is one of them
bump-netbird version:
  nix-update --flake netbird --version {{version}} --override-filename modules/netbird/package.nix
  nix-update --flake netbird-ui --version skip --override-filename modules/netbird/package.nix

# Re-render docs/topology/ from the host configurations; commit the result
topology:
  #!/usr/bin/env bash
  set -euo pipefail
  system=$(nix config show system)
  out=$(nix build --no-link --print-out-paths ".#topology.$system.config.output")
  mkdir -p docs/topology
  rm -f docs/topology/*.svg
  install -m 644 "$out"/*.svg docs/topology/

# Install a host from scratch over root SSH with nixos-anywhere (wipes its disks); passes the host's facter report when one exists
clean-deploy system address *args:
  #!/usr/bin/env bash
  set -euo pipefail
  if [ "$(nix eval --json .#lib.hetznerNodes --apply 'n: n ? "{{system}}"')" = true ]; then
    facter=(--generate-hardware-config nixos-facter modules/hosts/legion/facter.json)
  elif [ -f "modules/hosts/{{system}}/facter.json" ]; then
    facter=(--generate-hardware-config nixos-facter "modules/hosts/{{system}}/facter.json")
  else
    facter=()
  fi
  nix run github:nix-community/nixos-anywhere/1.13.0 -- ${facter[@]+"${facter[@]}"} --flake .#{{system}} --target-host root@{{address}} {{args}}

# Deploy a NixOS host; Legion profiles must already be available to copy
[positional-arguments]
deploy system *args:
  #!/usr/bin/env bash
  set -euo pipefail
  system=$1
  shift
  if [[ $system == artemis ]]; then
    exec deploy ".#$system" "$@"
  fi
  for arg; do
    case "$arg" in
      --remote-build | --remote-build=* | --)
        echo "Legion deploys only copy realized profiles; run 'just prepush $system' to prepare one." >&2
        exit 2
        ;;
    esac
  done
  exec deploy ".#$system" "$@" -- --max-jobs 0 --option builders ""

# Regenerate .sops.yaml from the shards each host reads; the sops-config check fails while it is stale
sops-config:
  nix eval --raw '.#lib.sopsConfig' > .sops.yaml.tmp && mv .sops.yaml.tmp .sops.yaml

# Run this after `just sops-config` changes a recipient; re-keys every shard
sops-updatekeys:
  fd --full-path "$(nix eval --raw '.#lib.sopsShardRegex')" modules -x sops updatekeys -y

# Edit or create a secrets shard; a new shard needs its consumer and `just sops-config` first. Without a path, pick one with fzf
sops-edit path="":
  #!/usr/bin/env bash
  set -euo pipefail
  file={{quote(path)}}
  [ -n "$file" ] || file=$(fd --full-path "$(nix eval --raw '.#lib.sopsShardRegex')" modules | fzf)
  [ -n "$file" ] && sops "$file"

# Regenerate dns/nodes.json from flake.lib.legionNodes; the legion-nodes-json check fails while it is stale
dns-nodes:
  nix eval --raw '.#lib.legionNodesJson' > dns/nodes.json.tmp && mv dns/nodes.json.tmp dns/nodes.json

# Preview dns/dnsconfig.js against live Cloudflare; read-only — the push happens in CI on merge to main
dns-preview *args:
  CLOUDFLARE_API_TOKEN=$(sops -d --extract '["cloudflare"]["dns-token"]' modules/edge/cloudflare/secrets.yaml) dnscontrol preview --config dns/dnsconfig.js --creds dns/creds.json {{args}}

# Compare live Hetzner Cloud firewall/Volume state to the flake; read-only, uses the operator's hcloud context
hcloud-drift:
  ./modules/hosts/legion/hcloud/check.sh

# Converge the `legion` Cloud Firewall to the flake after reading `just hcloud-drift`; Volumes it only reports on, since creating, formatting, growing or moving one is a state change
hcloud-apply:
  ./modules/hosts/legion/hcloud/apply.sh

# Compare ricklent's Linode firewall to the flake; read-only. Token: $LINODE_TOKEN, else the read token in the admin stash
linode-drift:
  #!/usr/bin/env bash
  set -euo pipefail
  LINODE_TOKEN=${LINODE_TOKEN:-$(sops -d --extract '["linode"]["read-token"]' modules/base/sops/secrets.admin.yaml)}
  export LINODE_TOKEN
  ./modules/hosts/ricklent/linode-firewall/check.sh

# Run from the installer: wipe, partition, format and mount the host's disks per its disko config
disko-format system sudo="sudo":
  {{sudo}} disko -f .#{{system}} --mode destroy,format,mount

# Run ON artemis, as root, BEFORE switching to a persistence.* change — impermanence never migrates data into /persist on its own
migrate-persist flake="." sudo="sudo":
  {{sudo}} nix shell nixpkgs#jq nixpkgs#rsync -c ./modules/hosts/artemis/migrate-persist.sh {{flake}}

# List paths in artemis's /persist that no persistence.* entry declares (read-only)
persist-orphans *host:
  ./modules/hosts/artemis/persist-orphans.sh . {{host}}

# Run from the installer after disko-format: install the host's configuration
install system sudo="sudo":
  {{sudo}} nixos-install --flake .#{{system}}

# Build and cache changed systems, or prepare one named NixOS host's deploy profile
prepush target="":
  #!/usr/bin/env bash
  set -euo pipefail
  target={{quote(target)}}
  host=$(nix eval --raw .#deploy.nodes.artemis.hostname)
  push="https://$(nix eval --raw .#lib.cachePushHostname)"
  garret="github:jeiang/garret/$(jq -r '.garret.rev' .tack/pins.lock.json)#garret"
  differs() { [ "$(nix eval --raw "$main#$1")" != "$(nix eval --raw ".#$1")" ]; }
  if [ -n "$target" ]; then
    linux=(".#nixosConfigurations.$target.config.system.build.toplevel" ".#deploy.nodes.$target.profiles.system.path")
  else
    git fetch origin main
    main="git+file://$PWD?rev=$(git rev-parse origin/main)&shallow=1"
    linux=()
    for h in $(nix eval --json .#nixosConfigurations --apply builtins.attrNames | jq -r '.[]'); do
      if differs "nixosConfigurations.$h.config.system.build.toplevel.drvPath"; then
        linux+=(".#nixosConfigurations.$h.config.system.build.toplevel" ".#deploy.nodes.$h.profiles.system.path")
      fi
    done
  fi
  if [ "${#linux[@]}" -gt 0 ]; then
    outs=$(nix build --eval-store auto --store "ssh-ng://$host" --no-link --print-out-paths "${linux[@]}")
    ssh "$host" bash -s <<EOF
  set -euo pipefail
  g=\$(nix build --no-link --print-out-paths '$garret')/bin/garret
  \$g whoami >/dev/null 2>&1 || \$g login $push
  \$g push $(echo $outs)
  EOF
  fi
  if [ -z "$target" ] && differs darwinConfigurations.zakkart.config.system.build.toplevel.drvPath; then
    out=$(nix build --no-link --print-out-paths .#darwinConfigurations.zakkart.config.system.build.toplevel)
    g=$(nix build --no-link --print-out-paths "$garret")/bin/garret
    "$g" whoami >/dev/null 2>&1 || "$g" login "$push"
    "$g" push "$out"
  fi

# Generate an image with Qwen-Image 2.1 (sd-cli args, e.g. -p "..." -o out.png; add -r in.png to edit); the first run downloads the weights to ~/.cache/qwen-image-2.1
[no-cd, positional-arguments]
qwen-image *args:
  nix run {{justfile_directory()}}#qwen-image -- "$@"

# Copy iCloud movie files or show folders into artemis's media import queue, one verified file at a time; deletes nothing
[no-cd, positional-arguments]
icloud-media-import +paths:
  nix shell {{justfile_directory()}}#rsync -c {{justfile_directory()}}/modules/media/icloud-import.sh "$(nix eval --raw {{justfile_directory()}}#deploy.nodes.artemis.hostname)" "$(nix eval --raw {{justfile_directory()}}#lib.mediaImportDir)" "$(nix eval --raw {{justfile_directory()}}#lib.mediaIncomingDir)" "$@"

# The nb-nix token: $NETBIRD_TOKEN_FILE, else the one in the admin stash
_netbird-token:
  #!/usr/bin/env bash
  set -euo pipefail
  if [ -n "${NETBIRD_TOKEN_FILE:-}" ]; then cat "$NETBIRD_TOKEN_FILE"; else sops -d --extract '["netbird"]["nb-nix-token"]' modules/base/sops/secrets.admin.yaml; fi

# Plan NetBird management changes (modules/netbird/management) against live state; read-only. Token: $NETBIRD_TOKEN_FILE, else the nb-nix token in the admin stash
netbird-plan *args:
  #!/usr/bin/env bash
  set -euo pipefail
  NETBIRD_API_TOKEN=$({{just_executable()}} _netbird-token)
  export NETBIRD_API_TOKEN
  desired=$(nix build --no-link --print-out-paths .#netbird-desired)
  nix run {{justfile_directory()}}#nb-nix -- plan -c "$desired" -o .netbird-plan.json {{args}}

# Apply the plan the last `just netbird-plan` wrote (add --allow-risky for deletes and other risky changes); refused if live state changed since
netbird-apply *args:
  #!/usr/bin/env bash
  set -euo pipefail
  NETBIRD_API_TOKEN=$({{just_executable()}} _netbird-token)
  export NETBIRD_API_TOKEN
  nix run {{justfile_directory()}}#nb-nix -- apply {{args}} .netbird-plan.json

# Plan Pocket ID group and OIDC client changes (pocketId.* options) against live state; read-only. Add --rotate clients/ID to replace a client secret
pocket-id-plan *args:
  #!/usr/bin/env bash
  set -euo pipefail
  POCKET_ID_API_KEY=$(sops -d --extract '["pocket-id"]["static-api-key"]' modules/services/pocket-id/secrets.yaml)
  export POCKET_ID_API_KEY
  desired=$(nix build --no-link --print-out-paths .#pocket-id-desired)
  nix run {{justfile_directory()}}#pocket-id-nix -- plan -c "$desired" -o .pocket-id-plan.json {{args}}

# Apply the plan the last `just pocket-id-plan` wrote (add --allow-risky for deletes, rotations and wider access); refused if live state changed since
pocket-id-apply *args:
  #!/usr/bin/env bash
  set -euo pipefail
  POCKET_ID_API_KEY=$(sops -d --extract '["pocket-id"]["static-api-key"]' modules/services/pocket-id/secrets.yaml)
  export POCKET_ID_API_KEY
  nix run {{justfile_directory()}}#pocket-id-nix -- apply {{args}} .pocket-id-plan.json

# Delete every live peer named <node>; enrollment registers under the same name, and two peers sharing one name make netbird-plan ambiguous
netbird-forget node:
  #!/usr/bin/env bash
  set -euo pipefail
  NETBIRD_API_TOKEN=$({{just_executable()}} _netbird-token)
  server=https://$(nix eval --raw '.#lib.netbirdDomain')
  ids=$(curl --silent --show-error --fail -H "Authorization: Token $NETBIRD_API_TOKEN" -H 'Accept: application/json' "$server/api/peers" | jq -r --arg name "{{node}}" '.[] | select(.name == $name or .hostname == $name) | .id')
  if [ -z "$ids" ]; then
    echo "no peer named {{node}}"
    exit 0
  fi
  for id in $ids; do
    curl --silent --show-error --fail -X DELETE -H "Authorization: Token $NETBIRD_API_TOKEN" "$server/api/peers/$id"
    echo "deleted peer $id ({{node}})"
  done

# Enroll over public root SSH, removing the old peer first so a re-enrolled node keeps one peer; setup_key_file is a root-only path on the target
netbird-enroll node address setup_key_file identity:
  #!/usr/bin/env bash
  set -euo pipefail
  {{just_executable()}} netbird-forget "{{node}}"
  ssh -i "{{identity}}" -o IdentitiesOnly=yes "root@{{address}}" "systemctl start netbird && netbird up --hostname '{{node}}' --setup-key-file '{{setup_key_file}}' && rm -f '{{setup_key_file}}'"

# nh runs elevated commands with HOME="" on macOS, so root's nix puts its Sentry
# database in ./.cache of the working directory; / is read-only, so none is made.
[doc('Run nh against this flake (e.g. just nh darwin switch)')]
nh *args:
  cd / && NH_FLAKE={{justfile_directory()}} nh {{args}}

# Copy cached profiles to all Legion hosts; passes --skip-checks itself
[positional-arguments]
deploy-legion *args:
  #!/usr/bin/env bash
  set -euo pipefail
  summary=""
  failed=0
  nodes=$(nix eval --raw '.#lib.legionNodes' --apply 'nodes: builtins.concatStringsSep "\n" (builtins.attrNames nodes)')
  for node in $nodes; do
    if {{quote(just_executable())}} deploy "$node" --skip-checks "$@"; then
      summary+="  $node ok"$'\n'
    else
      summary+="  $node FAILED"$'\n'
      failed=1
    fi
  done
  echo "deploy-legion summary:"
  printf '%s' "$summary"
  exit "$failed"

# Query VictoriaMetrics with MetricsQL, e.g. `just metrics 'up == 0'`; answers over NetBird to zakkart only
metrics query:
  curl --fail-with-body -sS --connect-timeout 5 "$(nix eval --raw '.#lib.victoriaMetricsMeshUrl')/api/v1/query" --data-urlencode query={{quote(query)}}

# Query VictoriaLogs with LogsQL, newest first, e.g. `just logs '_time:1h _HOSTNAME:artemis error'`
logs query limit="50":
  curl --fail-with-body -sS --connect-timeout 5 "$(nix eval --raw '.#lib.victoriaLogsMeshUrl')/select/logsql/query" --data-urlencode query={{quote(query)}} --data-urlencode limit={{quote(limit)}}

# Compare each NixOS host's running system with the one CI reported for main
status:
  #!/usr/bin/env bash
  set -euo pipefail
  reported=$(gh api 'repos/jeiang/.dotfiles/commits/main/status?per_page=100' --jq '.statuses[] | "\(.context) \(.description)"')
  for entry in $(nix eval --raw '.#deploy.nodes' --apply 'nodes: builtins.concatStringsSep "\n" (builtins.attrValues (builtins.mapAttrs (name: node: "${name}=${node.hostname}") nodes))'); do
    node=${entry%%=*}
    want=$(awk -v context="system/$node" '$1 == context {print $2}' <<<"$reported")
    running=$(ssh "${entry#*=}" readlink -f /run/current-system)
    if [ "$running" = "$want" ]; then
      echo "$node: on main"
    else
      echo "$node: runs $running, main is ${want:-not reported yet}"
    fi
  done

# Run a command over SSH on every Legion node; prints a per-node summary and fails if any node failed
legion-run *command:
  #!/usr/bin/env bash
  set -euo pipefail
  summary=""
  failed=0
  for entry in $(nix eval --raw '.#lib' --apply 'lib: builtins.concatStringsSep "\n" (map (node: "${node}=${lib.nodeHostname node}") (builtins.attrNames lib.legionNodes))'); do
    node=${entry%%=*}
    if ssh "${entry#*=}" -- {{command}}; then
      summary+="  $node ok"$'\n'
    else
      summary+="  $node FAILED"$'\n'
      failed=1
    fi
  done
  echo "legion-run summary:"
  printf '%s' "$summary"
  exit "$failed"

# Recolor new wallpapers from assets/wallpapers/ into assets/wallpapers-kanabox/
wallpaper:
  @for f in assets/wallpapers/*.jpg assets/wallpapers/*.png; do [ -e "$f" ] || continue; [ -e "assets/wallpapers-kanabox/$(basename "$f")" ] && continue; nix run nixpkgs#lutgen -- apply -o "assets/wallpapers-kanabox/$(basename "$f")" "$f" -- $(nix eval --raw '.#lib.palette.kanaboxDarkHardHex' --apply 'p: builtins.concatStringsSep " " (builtins.attrValues p)'); done

# Register ~/.config/mcp/mcp.json's servers with Claude Code, in user scope
mcp-register-claude:
  #!/usr/bin/env bash
  set -euo pipefail
  config=~/.config/mcp/mcp.json
  for s in $(jq -r '.mcpServers | keys[]' "$config"); do
    claude mcp remove --scope user "$s" >/dev/null 2>&1 || true
    claude mcp add-json --scope user "$s" "$(jq -c ".mcpServers.$s" "$config")"
  done

# Register ~/.config/mcp/mcp.json's servers with Codex
mcp-register-codex:
  #!/usr/bin/env bash
  set -euo pipefail
  config=~/.config/mcp/mcp.json
  for s in $(jq -r '.mcpServers | keys[]' "$config"); do
    codex mcp remove "$s" >/dev/null 2>&1 || true
    mapfile -t args < <(jq -r ".mcpServers.$s.args[]? // empty" "$config")
    envs=()
    while IFS= read -r kv; do envs+=(--env "$kv"); done < <(jq -r ".mcpServers.$s.env // {} | to_entries[] | \"\(.key)=\(.value)\"" "$config")
    codex mcp add "$s" "${envs[@]}" -- "$(jq -r ".mcpServers.$s.command" "$config")" "${args[@]}"
  done

# Register ~/.config/mcp/mcp.json's servers with Claude Code and Codex
mcp-register: mcp-register-claude mcp-register-codex

# Render mononoki-liga's built ligatures beside plain mononoki and Fira Code, and the Fira Code ones left out
font-preview:
  @printf '%s\n' "$(nix build --no-link --print-out-paths .#mononoki-liga-preview)"/*.png
