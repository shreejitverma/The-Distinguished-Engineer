#!/bin/sh
# Map the platform to ARCH-OS, or refuse. Only the kernel and CPU are decided here; the C
# library (glibc or musl) is a separate probe because uname cannot see it.
#   detect-target.sh            use uname -s and uname -m
#   detect-target.sh OS MACHINE use the given values (for tests and cross-installs)
# Exit codes: 0 supported, 1 unsupported, 2 usage error.

set -u

fail() {
  printf 'detect-target: %s\n' "$1" >&2
  exit "${2:-1}"
}

main() {
  case $# in
    0)
      os=$(uname -s) || fail 'uname -s failed'
      machine=$(uname -m) || fail 'uname -m failed'
      ;;
    2)
      os=$1
      machine=$2
      ;;
    *) fail 'usage: detect-target.sh [OS MACHINE]' 2 ;;
  esac

  case $os in
    Linux) kernel=linux ;;
    Darwin) kernel=darwin ;;
    *) fail "unsupported OS: $os" ;;
  esac

  # Under Rosetta 2 a native-looking x86_64 process on Apple silicon sees uname -m = x86_64,
  # while sysctl reports the real hardware.
  if [ "$kernel" = darwin ] && [ "$machine" = x86_64 ]; then
    arm64=$(sysctl -n hw.optional.arm64 2>/dev/null) || arm64=''
    if [ "$arm64" = 1 ]; then
      machine=arm64
    fi
  fi

  case $machine in
    x86_64 | amd64) cpu=x86_64 ;;
    aarch64 | arm64) cpu=aarch64 ;;
    *) fail "unsupported CPU: $machine" ;;
  esac
  printf '%s-%s\n' "$cpu" "$kernel"
}

main ${1+"$@"}
