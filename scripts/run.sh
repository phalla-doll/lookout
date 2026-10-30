#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:---show}"
if [[ "$mode" != --show && "$mode" != --window ]]; then
    echo 'Usage: scripts/run.sh [--show|--window]' >&2
    exit 2
fi
./scripts/build-app.sh debug
open build/Lookout.app --args "$mode"
