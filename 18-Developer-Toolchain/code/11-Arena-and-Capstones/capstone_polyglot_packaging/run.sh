#!/usr/bin/env bash
# requires: network
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LC_ALL=C
export PYTHONUNBUFFERED=1

python3 "${SCRIPT_DIR}/pipeline.py"
