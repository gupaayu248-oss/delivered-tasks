#!/usr/bin/env bash
# Reference fix: applies solution/fix.patch (include/nlohmann/detail/json_pointer.hpp, include/nlohmann/json.hpp and the
# amalgamated single_include/nlohmann/json.hpp) to /app. Offline and idempotent: does nothing when already applied.
set -eu
cd /app
if git apply --check -R --whitespace=nowarn /solution/fix.patch 2>/dev/null; then
  echo "fix.patch is already applied"
  exit 0
fi
git apply --whitespace=nowarn /solution/fix.patch
