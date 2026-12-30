#!/usr/bin/env bash
# Reference fix: applies solution/fix.patch (14 runtime files under packages/vitest/src, packages/utils/src and
# packages/web-worker/src) to the base commit in /app. Offline and idempotent.
set -euo pipefail
cd /app
P=/solution/fix.patch
[ -f "$P" ] || P="$(cd "$(dirname "$0")" && pwd)/fix.patch"
if git apply --check -R "$P" >/dev/null 2>&1; then
  echo "fix.patch already applied"
  exit 0
fi
git apply --whitespace=nowarn "$P"
echo "fix.patch applied"
