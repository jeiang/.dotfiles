#!/usr/bin/env bash
set -euo pipefail
system=$(nix config show system)
out=$(nix build --no-link --print-out-paths ".#topology.$system.config.output")
if ! diff -ru docs/topology "$out" >&2; then
  echo "docs/topology is stale; run: just topology" >&2
  exit 1
fi
