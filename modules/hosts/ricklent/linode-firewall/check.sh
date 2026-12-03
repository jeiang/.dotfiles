#!/usr/bin/env bash
# Read-only: compares the inbound rules of the firewall attached to ricklent's
# Linode instance against the flake's expected rules, and exits non-zero on any
# difference.
set -euo pipefail

# LINODE_TOKEN: a Linode personal access token with linodes and firewalls read.
# `just linode-drift` exports the one in the admin stash, or the one in the
# environment when set.
if [ -z "${LINODE_TOKEN:-}" ]; then
  echo "error: LINODE_TOKEN must hold a Linode personal access token with linodes and firewalls read" >&2
  exit 1
fi

# LINODE_DRIFT_EXPECTED lets a test stand in for the flake evaluation.
expected_json="${LINODE_DRIFT_EXPECTED:-$(nix eval --raw '.#lib.linodeFirewallExpectedJson')}"
api="${LINODE_API_URL:-https://api.linode.com/v4}"

api_get() {
  curl --silent --show-error --fail --header "Authorization: Bearer $LINODE_TOKEN" "$api$1"
}

drift=0

# Prints every line only one side has, labelled by which side, and keeps going.
# diff's exit 1 ("differs") is the expected drift signal, so it's captured
# explicitly rather than left to trip `set -e`; diff exiting >1 (a real diff
# failure) still aborts the script, fail-closed.
diff_lines() {
  local label=$1 expected=$2 live=$3
  local result status
  result=$(diff <(printf '%s\n' "$expected") <(printf '%s\n' "$live") 2>&1) && status=0 || status=$?
  case "$status" in
  0) return 0 ;;
  1)
    drift=1
    echo "== $label drift =="
    echo "$result" | sed -e 's/^</  expected only: /' -e 's/^>/  live only:     /' -e '/^---$/d'
    ;;
  *)
    echo "error: diff failed comparing $label (exit $status)" >&2
    echo "$result" >&2
    exit "$status"
    ;;
  esac
}

instance_ipv4=$(jq -r '.instanceIPv4' <<<"$expected_json")
instance_id=$(api_get /linode/instances | jq -r --arg ip "$instance_ipv4" '[.data[] | select(.ipv4 | index($ip))] | first | .id // empty')
if [ -z "$instance_id" ]; then
  echo "no Linode instance holds $instance_ipv4" >&2
  exit 1
fi

# The instance uses Linode Interfaces, where a firewall attaches to an
# interface rather than to the Linode: /linode/instances/{id}/firewalls
# answers 400 for these.
interfaces=$(api_get "/linode/instances/$instance_id/interfaces")
mapfile -t firewall_ids < <(jq -r '.interfaces[] | select(.firewall_id != null) | .firewall_id' <<<"$interfaces" | sort -u)
case "${#firewall_ids[@]}" in
0)
  echo "no firewall is attached to an interface of instance $instance_id" >&2
  exit 1
  ;;
1) ;;
*)
  echo "instance $instance_id has ${#firewall_ids[@]} firewalls attached; expected exactly one" >&2
  exit 1
  ;;
esac

rules=$(api_get "/networking/firewalls/${firewall_ids[0]}/rules")

expected_rules=$(jq -S -c '.rules[] | {direction, protocol, port, sourceIps: (.sourceIps | sort)}' <<<"$expected_json" | sort -u)
# One API rule can carry a comma-separated port list, so each port becomes its
# own comparable entry. ICMP stays operator-managed; it must never fail this
# check.
live_rules=$(jq -S -c '
  .inbound[]
  | select(.action == "ACCEPT" and (.protocol | ascii_downcase) != "icmp")
  | . as $rule
  | ($rule.addresses.ipv4 + $rule.addresses.ipv6 | sort) as $sourceIps
  | ($rule.ports // "" | split(",") | map(gsub("^[[:space:]]+|[[:space:]]+$"; "")) | map(select(. != "")))
  | .[]
  | {direction: "in", protocol: ($rule.protocol | ascii_downcase), port: ., sourceIps: $sourceIps}
' <<<"$rules" | sort -u)

diff_lines "firewall inbound rules" "$expected_rules" "$live_rules"

if [ "$drift" -eq 0 ]; then
  echo "no drift: the Linode firewall matches the flake"
else
  echo "the Linode firewall has drifted from the flake" >&2
fi

exit "$drift"
