#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export LC_ALL=C
export PYTHONUNBUFFERED=1
export PYTHONDONTWRITEBYTECODE=1

python3 "${SCRIPT_DIR}/test_resolver.py"
echo
python3 "${SCRIPT_DIR}/walkthrough.py"
