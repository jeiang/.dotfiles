#!/usr/bin/env bash
# Usage: apply.sh <apply.sh> <the flake's expected JSON file>
# Runs apply.sh against live state rendered from the flake's own expected JSON,
# then against one mutation per case. A fake `hcloud` serves the case directory
# and records every mutating call it is asked to make.
set -euo pipefail

script=$1
flake_expected=$2

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

export HCLOUD_TOKEN=test
HCLOUD_APPLY_EXPECTED=$(cat "$flake_expected")
export HCLOUD_APPLY_EXPECTED

# shellcheck disable=SC2329 # the script under test calls it through export -f
hcloud() {
  case "$1 $2" in
  "firewall describe") cat "$HCLOUD_TEST_DIR/firewall.json" ;;
  "server list") cat "$HCLOUD_TEST_DIR/servers.json" ;;
  "volume list") cat "$HCLOUD_TEST_DIR/volumes.json" ;;
  "firewall replace-rules")
    cat >"$HCLOUD_TEST_DIR/rules.json"
    echo "$*" >>"$HCLOUD_TEST_DIR/calls"
    ;;
  *) echo "$*" >>"$HCLOUD_TEST_DIR/calls" ;;
  esac
}
export -f hcloud

fail=0

report() {
  echo "FAIL $1: $2" >&2
  sed 's/^/    /' "$work/$1.out" >&2
  fail=1
}

# Live state as the flake declares it: no drift, no calls to make.
render() {
  local dir=$1
  mkdir -p "$dir"
  jq '.firewall.attachments + [.volumes[].node] | unique | to_entries | map({id: (.key + 1), name: .value})' \
    "$flake_expected" >"$dir/servers.json"
  jq --slurpfile servers "$dir/servers.json" '
    ($servers[0] | map({(.name): .id}) | add) as $ids
    | {
        id: 1,
        name: .firewall.name,
        rules: [.firewall.rules[] | {direction, protocol, port, source_ips: .sourceIps, destination_ips: [], description: null}],
        applied_to: [.firewall.attachments[] | {type: "server", server: {id: $ids[.]}}]
      }
  ' "$flake_expected" >"$dir/firewall.json"
  jq --slurpfile servers "$dir/servers.json" '
    ($servers[0] | map({(.name): .id}) | add) as $ids
    | [.volumes[] | {id: 0, name, size: .sizeGiB, server: $ids[.node]}]
  ' "$flake_expected" >"$dir/volumes.json"
  : >"$dir/calls"
}

case_dir() {
  local dir="$work/$1"
  render "$dir"
  echo "$dir"
}

status=0

run_case() {
  status=0
  HCLOUD_TEST_DIR="$work/$1" bash "$script" >"$work/$1.out" 2>&1 || status=$?
}

expect_ok() {
  [ "$status" -eq 0 ] || report "$1" "expected exit 0, got $status"
}

expect_failure() {
  local name=$1 needle
  shift
  [ "$status" -ne 0 ] || report "$name" "expected a nonzero exit, got 0"
  for needle in "$@"; do
    grep -qF "$needle" "$work/$name.out" || report "$name" "missing '$needle' in output"
  done
}

expect_calls() {
  local name=$1 expected got
  shift
  expected=$(printf '%s\n' "$@")
  got=$(cat "$work/$name/calls")
  [ "$expected" = "$got" ] || report "$name" "expected calls:
$expected
got:
$got"
}

expect_no_calls() {
  [ -s "$work/$1/calls" ] && report "$1" "expected no calls, got:
$(cat "$work/$1/calls")"
  return 0
}

# --- converged: nothing to do, and a second run stays that way ---------------
dir=$(case_dir converged)
run_case converged
expect_ok converged
expect_no_calls converged
grep -qF "no difference" "$work/converged.out" || report converged "missing 'no difference' in output"

# --- a stale rule and an operator ICMP rule ---------------------------------
dir=$(case_dir rules)
jq '.rules += [
  {direction: "in", protocol: "tcp", port: "1234", source_ips: ["0.0.0.0/0"], destination_ips: [], description: null},
  {direction: "in", protocol: "icmp", port: null, source_ips: ["0.0.0.0/0"], destination_ips: [], description: "operator"}
]' "$dir/firewall.json" >"$dir/firewall.json.tmp"
mv "$dir/firewall.json.tmp" "$dir/firewall.json"
run_case rules
expect_ok rules
expect_calls rules "firewall replace-rules --rules-file - legion"
grep -qF "replaced the rules" "$work/rules.out" || report rules "missing 'replaced the rules' in output"
if [ "$(jq '[.[] | select(.port == "1234")] | length' "$dir/rules.json")" != 0 ]; then
  report rules "the stale rule survived replace-rules"
fi
if [ "$(jq '[.[] | select(.protocol == "icmp" and .description == "operator")] | length' "$dir/rules.json")" != 1 ]; then
  report rules "replace-rules dropped or changed the live ICMP rule"
fi

# --- a server attached that the flake does not declare, one missing ---------
dir=$(case_dir attachments)
jq '.[0:0] + [{id: 99, name: "stray"}] + .' "$dir/servers.json" >"$dir/servers.json.tmp"
mv "$dir/servers.json.tmp" "$dir/servers.json"
jq '.applied_to = [{type: "server", server: {id: 99}}] + (.applied_to[1:])' "$dir/firewall.json" >"$dir/firewall.json.tmp"
mv "$dir/firewall.json.tmp" "$dir/firewall.json"
missing=$(jq -r '.firewall.attachments[0]' "$flake_expected")
run_case attachments
expect_ok attachments
expect_calls attachments \
  "firewall apply-to-resource --type server --server $missing legion" \
  "firewall remove-from-resource --type server --server stray legion"

# --- a Volume the flake declares that is detached ---------------------------
if [ "$(jq '.volumes | length' "$flake_expected")" -gt 0 ]; then
  dir=$(case_dir volume_detached)
  jq '.[0].server = null' "$dir/volumes.json" >"$dir/volumes.json.tmp"
  mv "$dir/volumes.json.tmp" "$dir/volumes.json"
  volume=$(jq -r '.volumes[0].name' "$flake_expected")
  node=$(jq -r '.volumes[0].node' "$flake_expected")
  run_case volume_detached
  expect_ok volume_detached
  expect_calls volume_detached "volume attach --server $node $volume"

  # --- a Volume on another node: a migration, never an apply -----------------
  dir=$(case_dir volume_elsewhere)
  other=$(jq -r --arg node "$node" '.firewall.attachments + [.volumes[].node] | unique | map(select(. != $node)) | .[0]' "$flake_expected")
  other_id=$(jq -r --arg name "$other" '.[] | select(.name == $name) | .id' "$dir/servers.json")
  jq --argjson id "$other_id" '.[0].server = $id' "$dir/volumes.json" >"$dir/volumes.json.tmp"
  mv "$dir/volumes.json.tmp" "$dir/volumes.json"
  run_case volume_elsewhere
  expect_failure volume_elsewhere "moving a Volume is a state migration"
  expect_no_calls volume_elsewhere

  # --- a missing Volume: creation and formatting stay with the operator -----
  dir=$(case_dir volume_missing)
  jq 'del(.[0])' "$dir/volumes.json" >"$dir/volumes.json.tmp"
  mv "$dir/volumes.json.tmp" "$dir/volumes.json"
  run_case volume_missing
  expect_failure volume_missing "Volume $volume is missing" "hcloud volume create --name $volume"
  expect_no_calls volume_missing
fi

exit "$fail"
