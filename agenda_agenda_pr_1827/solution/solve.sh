#!/usr/bin/env bash
# Reference solution: one patch over the four graded source folders. Safe to run twice.
set -euo pipefail
cd /app
if git apply --reverse --check /solution/fix.patch 2>/dev/null; then
    echo "reference patch already applied"
    exit 0
fi
git apply --check /solution/fix.patch
git apply /solution/fix.patch
echo "reference patch applied"
