#!/usr/bin/env bats
# Tests for detect-target.sh: map uname output to ARCH-OS and refuse what it cannot name.
# Every script runs through run_lab so the matrix can swap the shell (LAB_SHELL).

setup() {
  load ../lib/lab
  detect="$BATS_TEST_DIRNAME/detect-target.sh"
  stubs="$BATS_TEST_TMPDIR/stubs"
  mkdir "$stubs"
}

# stub_sysctl VALUE: make `sysctl -n hw.optional.arm64` print VALUE, ahead of the real sysctl.
stub_sysctl() {
  printf '#!/bin/sh\nprintf "%%s\\n" "%s"\n' "$1" >"$stubs/sysctl"
  chmod +x "$stubs/sysctl"
}

@test "Linux CPUs map to ARCH-linux and the aliases collapse" {
  run_lab "$detect" Linux x86_64
  [ "$status" -eq 0 ]
  [ "$output" = 'x86_64-linux' ]
  run_lab "$detect" Linux amd64
  [ "$output" = 'x86_64-linux' ]
  run_lab "$detect" Linux aarch64
  [ "$output" = 'aarch64-linux' ]
  run_lab "$detect" Linux arm64
  [ "$output" = 'aarch64-linux' ]
}

@test "Darwin arm64 is aarch64-darwin" {
  run_lab "$detect" Darwin arm64
  [ "$status" -eq 0 ]
  [ "$output" = 'aarch64-darwin' ]
}

@test "an x86_64 process on Apple silicon (Rosetta) is reported as aarch64 when sysctl says arm64 is present" {
  stub_sysctl 1
  PATH="$stubs:$PATH" run_lab "$detect" Darwin x86_64
  [ "$status" -eq 0 ]
  [ "$output" = 'aarch64-darwin' ]
}

@test "an x86_64 Mac stays x86_64 when sysctl reports no arm64" {
  stub_sysctl 0
  PATH="$stubs:$PATH" run_lab "$detect" Darwin x86_64
  [ "$status" -eq 0 ]
  [ "$output" = 'x86_64-darwin' ]
}

@test "Linux x86_64 never consults sysctl" {
  stub_sysctl 1
  PATH="$stubs:$PATH" run_lab "$detect" Linux x86_64
  [ "$output" = 'x86_64-linux' ]
}

@test "unsupported OS and CPU exit 1 with a message that names the value" {
  run_lab "$detect" FreeBSD amd64
  [ "$status" -eq 1 ]
  [[ "$output" == *'unsupported OS: FreeBSD'* ]]
  run_lab "$detect" Linux riscv64
  [ "$status" -eq 1 ]
  [[ "$output" == *'unsupported CPU: riscv64'* ]]
}

@test "one argument or three is a usage error" {
  run_lab "$detect" Linux
  [ "$status" -eq 2 ]
  run_lab "$detect" Linux x86_64 extra
  [ "$status" -eq 2 ]
}

@test "with no arguments it reads the real uname" {
  os=$(uname -s)
  machine=$(uname -m)
  run_lab "$detect"
  case $os-$machine in
    Linux-x86_64 | Linux-amd64) [ "$output" = 'x86_64-linux' ] ;;
    Linux-aarch64 | Linux-arm64) [ "$output" = 'aarch64-linux' ] ;;
    Darwin-arm64) [ "$output" = 'aarch64-darwin' ] ;;
    Darwin-x86_64) [[ "$output" == *-darwin ]] ;;
    *) [ "$status" -eq 1 ] ;;
  esac
}
