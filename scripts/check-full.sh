#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
unset SWIFT_BUILD_DISABLE_SANDBOX
python=${PYTHON_BIN:-python3}
if [[ -z "${PYTHON_BIN:-}" && -x .venv/bin/python ]]; then python="$PWD/.venv/bin/python"; fi
node=${NODE24_BIN:-node}
if [[ -z "${NODE24_BIN:-}" && -x .build/node24/bin/node ]]; then node="$PWD/.build/node24/bin/node"; fi
scratch=$(mktemp -d "${TMPDIR:-/tmp}/mac-unplugged-full.XXXXXXXX")
trap 'rm -rf -- "$scratch"' EXIT
export MAC_UNPLUGGED_DB="$scratch/temporary.sqlite" BATTERY_SESSION_DB="$scratch/legacy.sqlite"
proof=$(python3 -I .codex/hooks/guard.py begin)
missing=0
"$node" -e 'process.exit(process.versions.node.split(".")[0] === "24" ? 0 : 1)' || {
    echo 'Missing Node.js 24. Set NODE24_BIN to its executable.' >&2; missing=1; }
"$python" -c 'import pyspark, yaml, tomllib' || {
    echo 'Use Python 3.11+ with requirements-dev.txt installed. Set PYTHON_BIN if needed.' >&2; missing=1; }
java -version || { echo 'Missing Java. Use JDK 21.' >&2; missing=1; }
if (( missing )); then echo 'Incomplete checks. Run scripts/check-fast.sh separately.' >&2; exit 2; fi
"$python" -B scripts/test_hooks.py
"$python" scripts/validate-setup.py
./scripts/check-fast.sh
NODE24_BIN="$node" BATTERY_HTTP_TEST=1 "$node" --test reporting/test.mjs
SPARK_LOCAL_IP=127.0.0.1 PYSPARK_PYTHON="$python" "$python" -m unittest discover -s analytics -p 'test_*.py'
plutil -lint scripts/Info.plist
CONFIGURATION=release ./scripts/build-app.sh
codesign --verify --strict dist/mac-unplugged.app
python3 -I .codex/hooks/guard.py pass "$proof"
echo "Full checks passed."
