#!/bin/sh
# fixture.sh DIR: build a home directory in which every startup file appends its own name to "$LOG".
# Each marker file is one portable line, so any shell that reads it records the read.
# Layout: the five zsh files, .profile, .bash_profile, .bashrc, envfile (for ENV), bashenvfile
# (for BASH_ENV), and zd/ holding the five zsh files again under a "zd-" prefix (for ZDOTDIR).
set -eu
dir=$1
mkdir -p "$dir/zd"

# marker FILE NAME: write a file whose only command appends NAME to the file named by $LOG.
marker() {
  # shellcheck disable=SC2016 # $LOG must reach the marker file unexpanded
  printf 'printf "%%s\\n" %s >>"$LOG"\n' "$2" >"$1"
}

for name in zshenv zprofile zshrc zlogin zlogout; do
  marker "$dir/.$name" "$name"
  marker "$dir/zd/.$name" "zd-$name"
done
marker "$dir/.profile" profile
marker "$dir/.bash_profile" bash_profile
marker "$dir/.bashrc" bashrc
marker "$dir/envfile" envfile
marker "$dir/bashenvfile" bashenv
