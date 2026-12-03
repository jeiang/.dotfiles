#!/usr/bin/env bash
# Converges the live Hetzner Cloud firewall to the flake's expected JSON:
# rules first, then attachments. Volumes are verified only -- creating,
# formatting, growing and moving one are state changes that stay with the
# operator (docs/runbooks/legion-move.md).
set -euo pipefail

if [ -z "${HCLOUD_TOKEN:-}" ] && ! hcloud context active >/dev/null 2>&1; then
  echo "error: no HCLOUD_TOKEN and no active hcloud context" >&2
  exit 1
fi

# HCLOUD_APPLY_EXPECTED lets a test stand in for the flake evaluation.
expected_json="${HCLOUD_APPLY_EXPECTED:-$(nix eval --raw '.#lib.hcloudDriftExpectedJson')}"

failed=0
fw_name=$(jq -r '.firewall.name' <<<"$expected_json")
live_fw=$(hcloud firewall describe "$fw_name" -o json)
live_servers=$(hcloud server list -o json)
server_name_by_id=$(jq -c '[.[] | {(.id | tostring): .name}] | add // {}' <<<"$live_servers")

# ICMP stays operator-managed, so the live ICMP rules are carried over:
# replace-rules writes the whole set and would otherwise drop them.
expected_rules=$(jq -S -c '.firewall.rules[] | {direction, protocol, port, source_ips: (.sourceIps | sort)}' <<<"$expected_json" | sort -u)
live_rules=$(jq -S -c '.rules[] | select(.protocol != "icmp") | {direction, protocol, port, source_ips: (.source_ips | sort)}' <<<"$live_fw" | sort -u)
if [ "$expected_rules" = "$live_rules" ]; then
  echo "firewall $fw_name: rules already match"
else
  live_icmp=$(jq -c '[.rules[] | select(.protocol == "icmp")]' <<<"$live_fw")
  jq -c --argjson icmp "$live_icmp" \
    '[.firewall.rules[] | {direction, protocol, port, source_ips: .sourceIps}] + $icmp | unique' <<<"$expected_json" |
    hcloud firewall replace-rules --rules-file - "$fw_name"
  echo "firewall $fw_name: replaced the rules"
fi

expected_attachments=$(jq -r '.firewall.attachments[]' <<<"$expected_json" | sort -u)
live_attachments=$(jq -r --argjson names "$server_name_by_id" '
  .applied_to[] | if .type == "server"
    then ($names[.server.id | tostring] // "server:\(.server.id)")
    else "label_selector:\(.label_selector.selector)"
    end
' <<<"$live_fw" | sort -u)

while read -r name; do
  [ -n "$name" ] || continue
  case "$name" in
  label_selector:* | server:*)
    echo "error: firewall $fw_name: cannot attach by $name" >&2
    failed=1
    ;;
  *)
    hcloud firewall apply-to-resource --type server --server "$name" "$fw_name"
    echo "firewall $fw_name: attached to $name"
    ;;
  esac
done < <(comm -23 <(printf '%s\n' "$expected_attachments") <(printf '%s\n' "$live_attachments"))

while read -r name; do
  [ -n "$name" ] || continue
  case "$name" in
  label_selector:*)
    echo "error: firewall $fw_name: attached by $name, which only the console can remove" >&2
    failed=1
    ;;
  *)
    hcloud firewall remove-from-resource --type server --server "$name" "$fw_name"
    echo "firewall $fw_name: detached from $name"
    ;;
  esac
done < <(comm -13 <(printf '%s\n' "$expected_attachments") <(printf '%s\n' "$live_attachments"))

live_volumes=$(hcloud volume list -o json)
while IFS=$'\t' read -r name size node; do
  live=$(jq -c --arg name "$name" 'map(select(.name == $name)) | first' <<<"$live_volumes")
  if [ -z "$live" ] || [ "$live" = "null" ]; then
    echo "error: Volume $name is missing; create it with 'hcloud volume create --name $name --size $size --server $node' and format it with its service key as the ext4 label before deploying" >&2
    failed=1
    continue
  fi
  live_size=$(jq -r '.size' <<<"$live")
  if [ "$live_size" -lt "$size" ]; then
    echo "error: Volume $name is $live_size GiB, declared $size GiB; grow it with 'hcloud volume resize --size $size $name' and resize the filesystem on $node" >&2
    failed=1
  elif [ "$live_size" -gt "$size" ]; then
    echo "error: Volume $name is $live_size GiB, larger than the declared $size GiB; declare the size it has" >&2
    failed=1
  fi
  live_node=$(jq -r --argjson names "$server_name_by_id" '.server as $s | if $s == null then "" else ($names[$s | tostring] // "server:\($s)") end' <<<"$live")
  if [ -z "$live_node" ]; then
    hcloud volume attach --server "$node" "$name"
    echo "Volume $name: attached to $node"
  elif [ "$live_node" != "$node" ]; then
    echo "error: Volume $name is attached to $live_node, declared on $node; moving a Volume is a state migration (docs/runbooks/legion-move.md)" >&2
    failed=1
  fi
done < <(jq -r '.volumes[] | [.name, (.sizeGiB | tostring), .node] | @tsv' <<<"$expected_json")

if [ "$failed" -ne 0 ]; then
  echo "hcloud: the firewall matches the flake; the Volumes above need the operator" >&2
  exit 1
fi
echo "no difference: live Hetzner Cloud state matches the flake"
