#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "${SCRIPT_DIR}"

CC="${CC:-cc}"
CFLAGS="-std=c11 -Wall -Wextra -Werror -pedantic -D_POSIX_C_SOURCE=200809L"

"${CC}" ${CFLAGS} -o capstone_shell lab_main.c parser.c executor.c

./capstone_shell
rm -f capstone_shell test_in.txt test_out.txt test_app.txt test_spawn.txt test_r1.txt test_r2.txt test_s0.txt test_s1.txt
