#!/usr/bin/env bash
# Reference fix: offline and idempotent.
set -euo pipefail
cd /app
PATCH="$(dirname "$(readlink -f "$0")")/fix.patch"
if git apply --check -R "$PATCH" >/dev/null 2>&1; then
  echo "reference fix already applied"
  exit 0
fi
git apply --whitespace=nowarn "$PATCH"
echo "reference fix applied"
