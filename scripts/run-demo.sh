#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset SWIFT_BUILD_DISABLE_SANDBOX
./scripts/build-app.sh
open -n dist/mac-unplugged.app --args --demo
