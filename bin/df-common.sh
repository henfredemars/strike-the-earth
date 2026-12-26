#!/bin/bash
# Shared settings for host-side wrappers. Source this file.
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
IMAGE=localhost/dfhack:53.18-r1
PORT=6080
URL="http://localhost:${PORT}/vnc.html?autoconnect=1&resize=scale"

if [ -z "${DF_PROFILE:-}" ] && [ -s "$ROOT/run/active-profile" ]; then
    DF_PROFILE=$(head -n 1 "$ROOT/run/active-profile")
fi
DF_PROFILE=${DF_PROFILE:-main}

case "$DF_PROFILE" in
    main)
        CONTAINER=df
        SAVE_DIR="$ROOT/saves"
        TEST_MODE=0
        ;;
    test)
        CONTAINER=df-test
        SAVE_DIR=${DF_SAVE_DIR:-$ROOT/test-saves}   # override: tests/bench/score.py
        TEST_MODE=1
        ;;
    *)
        echo "unknown DF_PROFILE: $DF_PROFILE (expected main or test)" >&2
        exit 2
        ;;
esac

export ROOT IMAGE PORT URL DF_PROFILE CONTAINER SAVE_DIR TEST_MODE
