#!/usr/bin/env bash
# Build, package, and launch the app.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh "${1:-release}"
echo "==> Launching..."
open dist/Rize.app
