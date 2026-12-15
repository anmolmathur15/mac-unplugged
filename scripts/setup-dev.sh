#!/bin/bash
# Project-local dependencies only. Install Xcode, Python 3.11+ and JDK 21 separately.
set -euo pipefail
cd "$(dirname "$0")/.."
python3 -c 'import tomllib' || { echo "Use Python 3.11 or newer." >&2; exit 2; }
if [[ ! -x .venv/bin/python ]]; then python3 -m venv .venv; fi
.venv/bin/python -m pip install -r requirements-dev.txt
if [[ -x .build/node24/bin/node ]]; then
    .build/node24/bin/node --version
elif ! "${NODE24_BIN:-node}" -e 'process.exit(process.versions.node.split(".")[0] === "24" ? 0 : 1)' 2>/dev/null; then
    [[ "$(uname -sm)" == "Darwin arm64" ]] || { echo 'Set NODE24_BIN to a Node 24 binary.' >&2; exit 2; }
    mkdir -p .build/node24
    (
        cd .build/node24
        archive=node-v24.24.0-darwin-arm64.tar.gz
        curl -fsSLo "$archive" "https://nodejs.org/dist/v24.24.0/$archive"
        echo "a729e07b7a04780eaf657544ab0a6d6c25a64a06f835cbc4caf50d9fe4126e14  $archive" | shasum -a 256 -c -
        tar -xzf "$archive" --strip-components=1 'node-v24.24.0-darwin-arm64/bin/node'
        bin/node --version
    )
fi
java -version
