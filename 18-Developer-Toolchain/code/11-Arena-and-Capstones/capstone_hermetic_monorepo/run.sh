#!/usr/bin/env bash
# requires: linux
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LC_ALL=C
export TZ=UTC
export SOURCE_DATE_EPOCH=1700000000
export PYTHONHASHSEED=0
export PYTHONUNBUFFERED=1

python3 "${SCRIPT_DIR}/runner.py"
