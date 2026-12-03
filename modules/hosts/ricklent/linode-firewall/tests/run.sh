#!/usr/bin/env bash
# Usage: run.sh <check.sh> <the flake's expected JSON file>
# Runs check.sh against a fake Linode API serving a firewall derived from the
# flake's own expected JSON, then against one mutation per case.
set -euo pipefail

script=$1
flake_expected=$2

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

export LINODE_TOKEN=test-token
export LINODE_API_URL=http://linode.test/v4
instance_ip=$(jq -r '.instanceIPv4' "$flake_expected")

# The fake API: two endpoints, and a case directory that can make it fail.
curl() {
  local url="" arg
  for arg in "$@"; do
    case "$arg" in
    http*) url=$arg ;;
    esac
  done
  if [ -e "$LINODE_TEST_DIR/fail" ]; then
    echo "fake curl: $url failed" >&2
    return 22
  fi
  case "$url" in
  "$LINODE_API_URL/linode/instances") cat "$LINODE_TEST_DIR/instances.json" ;;
  "$LINODE_API_URL/linode/instances/"*/firewalls) cat "$LINODE_TEST_DIR/firewalls.json" ;;
  *)
    echo "fake curl: unhandled $url" >&2
    return 22
    ;;
  esac
}
export -f curl

fail=0

report() {
  echo "FAIL $1: $2" >&2
  sed 's/^/    /' "$work/$1.out" >&2
  fail=1
}

# Live state as the flake declares it: every expected rule, plus the ICMP rule
# the operator keeps in the console.
render() {
  local dir=$1
  mkdir -p "$dir"
  jq --arg ip "$instance_ip" '{data: [{id: 8675309, label: "ricklent", ipv4: [$ip]}]}' \
    "$flake_expected" >"$dir/instances.json"
  jq '{
    data: [{
      id: 4242,
      label: "ricklent-firewall",
      rules: {
        inbound: ([.rules[] | {
          action: "ACCEPT",
          addresses: {
            ipv4: [.sourceIps[] | select(contains(":") | not)],
            ipv6: [.sourceIps[] | select(contains(":"))]
          },
          description: "declared",
          label: "declared",
          ports: .port,
          protocol: (.protocol | ascii_upcase)
        }] + [{action: "ACCEPT", addresses: {ipv4: ["0.0.0.0/0"], ipv6: ["::/0"]}, description: "operator", label: "ping", ports: null, protocol: "ICMP"}]),
        inbound_policy: "DROP",
        outbound: [],
        outbound_policy: "ACCEPT"
      }
    }]
  }' "$flake_expected" >"$dir/firewalls.json"
}

case_dir() {
  local dir="$work/$1"
  render "$dir"
  echo "$dir"
}

status=0

run_case() {
  status=0
  LINODE_TEST_DIR="$work/$1" LINODE_DRIFT_EXPECTED="$(cat "$flake_expected")" \
    bash "$script" >"$work/$1.out" 2>&1 || status=$?
}

expect_clean() {
  if [ "$status" -ne 0 ] || ! grep -qF "no drift" "$work/$1.out"; then
    report "$1" "expected no drift, exit $status"
  fi
}

expect_failure() {
  local name=$1 needle
  shift
  [ "$status" -ne 0 ] || report "$name" "expected a nonzero exit, got 0"
  for needle in "$@"; do
    grep -qF "$needle" "$work/$name.out" || report "$name" "missing '$needle' in output"
  done
}

# --- the declared rules, an operator ICMP rule, nothing else ----------------
dir=$(case_dir baseline)
run_case baseline
expect_clean baseline

# --- one API rule carrying two of the declared ports ------------------------
dir=$(case_dir combined_ports)
jq '
  .data[0].rules.inbound as $in
  | ([$in[] | select(.protocol == "TCP") | .ports] | join(", ")) as $ports
  | .data[0].rules.inbound =
      ([$in[] | select(.protocol != "TCP")]
       + [{action: "ACCEPT", addresses: {ipv4: ["0.0.0.0/0"], ipv6: ["::/0"]}, description: "", label: "", ports: $ports, protocol: "TCP"}])
' "$dir/firewalls.json" >"$dir/firewalls.json.tmp"
mv "$dir/firewalls.json.tmp" "$dir/firewalls.json"
run_case combined_ports
expect_clean combined_ports

# --- a declared rule missing from the console -------------------------------
dir=$(case_dir missing_rule)
jq '.data[0].rules.inbound |= ([.[] | select(.label != "declared")] + ([.[] | select(.label == "declared")][1:]))' \
  "$dir/firewalls.json" >"$dir/firewalls.json.tmp"
mv "$dir/firewalls.json.tmp" "$dir/firewalls.json"
run_case missing_rule
expect_failure missing_rule "expected only:"

# --- a port opened in the console and not declared --------------------------
dir=$(case_dir extra_rule)
jq '.data[0].rules.inbound += [{action: "ACCEPT", addresses: {ipv4: ["0.0.0.0/0"], ipv6: ["::/0"]}, description: "", label: "", ports: "9999", protocol: "TCP"}]' \
  "$dir/firewalls.json" >"$dir/firewalls.json.tmp"
mv "$dir/firewalls.json.tmp" "$dir/firewalls.json"
run_case extra_rule
expect_failure extra_rule "live only:"

# --- a declared rule narrowed to IPv4 only ----------------------------------
dir=$(case_dir narrowed_source)
jq '(.data[0].rules.inbound | map(if .label == "declared" then .addresses.ipv6 = [] else . end)) as $rules
  | .data[0].rules.inbound = $rules' \
  "$dir/firewalls.json" >"$dir/firewalls.json.tmp"
mv "$dir/firewalls.json.tmp" "$dir/firewalls.json"
run_case narrowed_source
expect_failure narrowed_source "expected only:" "live only:"

# --- nothing attached: the check cannot vouch for anything ------------------
dir=$(case_dir no_firewall)
jq '.data = []' "$dir/firewalls.json" >"$dir/firewalls.json.tmp"
mv "$dir/firewalls.json.tmp" "$dir/firewalls.json"
run_case no_firewall
expect_failure no_firewall "expected exactly one"

# --- the instance is not where the inventory says ---------------------------
dir=$(case_dir unknown_instance)
jq '.data[0].ipv4 = ["192.0.2.1"]' "$dir/instances.json" >"$dir/instances.json.tmp"
mv "$dir/instances.json.tmp" "$dir/instances.json"
run_case unknown_instance
expect_failure unknown_instance "no Linode instance holds $instance_ip"

# --- the API fails: never report that as clean ------------------------------
dir=$(case_dir api_fails)
touch "$dir/fail"
run_case api_fails
expect_failure api_fails "fake curl:"
if grep -qF "no drift" "$work/api_fails.out"; then
  report api_fails "printed 'no drift' despite the API failure"
fi

# --- no token: fail before asking anything ----------------------------------
dir=$(case_dir no_token)
status=0
LINODE_TEST_DIR="$dir" env -u LINODE_TOKEN bash "$script" >"$work/no_token.out" 2>&1 || status=$?
expect_failure no_token "LINODE_TOKEN"

exit "$fail"
