#!/bin/bash
# Shared settings for host-side wrappers. Source this file.
set -euo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
IMAGE=localhost/dfhack:53.18-r1

# Every wrapper takes a leading --test or --profile main|test. Without one, or
# DF_PROFILE, it means the real fort: both may be running at once.
case "${1:-}" in
    --test) DF_PROFILE=test; shift ;;
    --profile) DF_PROFILE=${2:?--profile needs main or test}; shift 2 ;;
esac
DF_PROFILE=${DF_PROFILE:-main}

case "$DF_PROFILE" in
    main)
        CONTAINER=df
        SAVE_DIR="$ROOT/saves"
        STATE_DIR="$ROOT"
        PORT=6080
        TEST_MODE=0
        ;;
    test)
        CONTAINER=df-test
        SAVE_DIR=${DF_SAVE_DIR:-$ROOT/test-saves}   # override: tests/bench/score.py
        STATE_DIR="$ROOT/test-state"   # its own config, run files and logs
        PORT=6090
        TEST_MODE=1
        ;;
    *)
        echo "unknown DF_PROFILE: $DF_PROFILE (expected main or test)" >&2
        exit 2
        ;;
esac

CONFIG_DIR="$STATE_DIR/config"
RUN_DIR="$STATE_DIR/run"
LOG_DIR="$STATE_DIR/logs"
URL="http://localhost:${PORT}/vnc.html?autoconnect=1&resize=scale"

export ROOT IMAGE PORT URL DF_PROFILE CONTAINER SAVE_DIR CONFIG_DIR RUN_DIR LOG_DIR TEST_MODE
