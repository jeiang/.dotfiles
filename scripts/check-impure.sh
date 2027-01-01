#!/usr/bin/env bash
set -euo pipefail
status=0
for file in "$@"; do
  case "$file" in
  docs/* | *.md | scripts/check-impure.sh) continue ;;
  esac
  [ -f "$file" ] || continue
  if grep -n -- '--impure' "$file" >&2; then
    echo "$file: --impure is forbidden; evaluate in pure mode" >&2
    status=1
  fi
done
exit "$status"
