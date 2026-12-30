#!/usr/bin/env bash
# Reference fix: apply solution/fix.patch to /app (offline, idempotent). The patch carries the exact CRLF line endings
# of build_package.bat and fullbench-dll.vcxproj, so it applies to the plain /app tree without Git metadata.
set -euo pipefail
cd /app
P="$(dirname "$(readlink -f "$0")")/fix.patch"
if git apply --reverse --check "$P" 2>/dev/null; then
    echo "fix already applied"
    exit 0
fi
git apply --check "$P"
git apply "$P"
echo "fix applied"
