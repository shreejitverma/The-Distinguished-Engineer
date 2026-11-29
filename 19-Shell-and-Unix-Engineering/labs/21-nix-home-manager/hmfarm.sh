#!/bin/sh
# hmfarm: a POSIX sh model of the file-placement half of Home Manager's activation.
# It follows modules/files.nix at nix-community/home-manager 5f5abf5e (checkLinkTargets,
# cleanOldGen, linkNewGen) but is a model: the "store" is a plain directory, hashes are
# cksum values, and a symlink is replaced by rm then ln, not by GNU ln's atomic
# temp-link-and-rename.
#
# Usage:
#   hmfarm.sh build STORE REL=CONTENT...   build a generation and print its path
#   hmfarm.sh switch STORE OLDGEN NEWGEN   check collisions, clean the old generation,
#                                          link the new one (OLDGEN is "-" on a first run)
# Environment: HOME is the target tree; HM_BACKUP_EXT and HM_BACKUP_OVERWRITE act like
# HOME_MANAGER_BACKUP_EXT and HOME_MANAGER_BACKUP_OVERWRITE.
set -eu

nl='
'

die() {
  printf '%s\n' "$*" >&2
  exit 1
}

# crc: print the cksum CRC of standard input.
crc() {
  out=$(cksum)
  printf '%s\n' "${out%% *}"
}

warn() {
  printf '%s\n' "$*"
}

# is_owned LINKTARGET: true when it points into a *-home-manager-files directory of the store.
is_owned() {
  case $1 in
    "$store"/*-home-manager-files/*) return 0 ;;
    *) return 1 ;;
  esac
}

cmd_build() {
  store=$1
  shift
  mkdir -p "$store"
  all=$(printf '%s\n' "$@" | crc)
  files=$store/$all-home-manager-files
  gen=$store/$all-home-manager-generation
  if [ ! -d "$gen" ]; then
    mkdir -p "$files" "$gen"
    for spec in "$@"; do
      rel=${spec%%=*}
      content=${spec#*=}
      fcrc=$(printf '%s' "$content" | crc)
      name=$(printf '%s' "$rel" | tr '/' '-')
      leaf=$store/$fcrc-hm_$name
      if [ ! -e "$leaf" ]; then
        printf '%s\n' "$content" >"$leaf"
        chmod 444 "$leaf"
      fi
      case $rel in
        */*) mkdir -p "$files/${rel%/*}" ;;
        *) ;;
      esac
      ln -s "$leaf" "$files/$rel"
    done
    ln -s "$files" "$gen/home-files"
  fi
  printf '%s\n' "$gen"
}

# list_files DIR: print every file and symlink below DIR, one per line.
list_files() {
  find "$1" \( -type f -o -type l \) -print
}

add_collision() {
  collisions=$collisions$1$nl
}

# check_collision SOURCE TARGET: classify an occupied target the way check-link-targets.sh does.
check_collision() {
  c_src=$1
  c_target=$2
  if cmp -s "$c_src" "$c_target"; then
    warn "Existing file '$c_target' is in the way of '$c_src', will be skipped since they are the same"
  elif [ ! -L "$c_target" ] && [ -n "${HM_BACKUP_EXT-}" ]; then
    c_backup=$c_target.$HM_BACKUP_EXT
    if [ -e "$c_backup" ] && [ -z "${HM_BACKUP_OVERWRITE-}" ]; then
      add_collision "Existing file '$c_backup' would be clobbered by backing up '$c_target'"
    elif [ -e "$c_backup" ]; then
      warn "Existing file '$c_target' is in the way of '$c_src' and '$c_backup' exists. Backup will be clobbered due to HM_BACKUP_OVERWRITE=1"
    else
      warn "Existing file '$c_target' is in the way of '$c_src', will be moved to '$c_backup'"
    fi
  else
    add_collision "Existing file '$c_target' would be clobbered"
  fi
}

# check_gen GEN: the whole check phase; it writes nothing and exits 1 on any collision.
check_gen() {
  newfiles=$(readlink "$1/home-files")
  list_files "$newfiles" >"$list"
  collisions=
  while IFS= read -r src; do
    rel=${src#"$newfiles"/}
    target=$HOME/$rel
    if [ -L "$target" ] && [ -e "$target" ]; then
      cur=$(readlink "$target")
      if ! is_owned "$cur"; then
        check_collision "$src" "$target"
      fi
    elif [ -e "$target" ]; then
      check_collision "$src" "$target"
    fi
  done <"$list"
  if [ -n "$collisions" ]; then
    printf '%s\n' 'Please do one of the following:' \
      '- Set HM_BACKUP_EXT to move the file to a new location in the same directory.' \
      '- Remove the files below by hand.'
    printf '%s' "$collisions"
    exit 1
  fi
}

# prune_parents REL: remove empty parent directories of REL, bottom up, stopping at the first
# one that is not empty (rmdir -p --ignore-fail-on-non-empty in the original).
prune_parents() {
  p=$1
  while :; do
    case $p in
      */*) p=${p%/*} ;;
      *) return 0 ;;
    esac
    rmdir "$HOME/$p" 2>/dev/null || return 0
  done
}

# clean_old OLDGEN NEWGEN: delete links of the old generation that the new one drops.
clean_old() {
  warn "Cleaning up orphan links from $HOME"
  oldfiles=$(readlink "$1/home-files")
  newfiles=$(readlink "$2/home-files")
  list_files "$oldfiles" >"$list"
  while IFS= read -r osrc; do
    rel=${osrc#"$oldfiles"/}
    target=$HOME/$rel
    if [ -e "$newfiles/$rel" ]; then
      continue
    fi
    cur=$(readlink "$target" 2>/dev/null || true)
    if is_owned "$cur"; then
      rm -f "$target"
      prune_parents "$rel"
    else
      warn "Path '$target' does not link into a Home Manager generation. Skipping delete."
    fi
  done <"$list"
}

# link_gen GEN: place one symlink per file of the new generation.
link_gen() {
  warn "Creating home file links in $HOME"
  newfiles=$(readlink "$1/home-files")
  list_files "$newfiles" >"$list"
  while IFS= read -r src; do
    rel=${src#"$newfiles"/}
    target=$HOME/$rel
    if [ -e "$target" ] && [ ! -L "$target" ] && [ -n "${HM_BACKUP_EXT-}" ]; then
      backup=$target.$HM_BACKUP_EXT
      if [ -e "$backup" ] && [ -n "${HM_BACKUP_OVERWRITE-}" ]; then
        rm -f "$backup"
      fi
      mv "$target" "$backup"
    fi
    if [ -e "$target" ] && [ ! -L "$target" ] && cmp -s "$src" "$target"; then
      continue
    fi
    if [ -L "$target" ]; then
      cur=$(readlink "$target")
      if [ "$cur" = "$src" ]; then
        continue
      fi
    fi
    if [ -d "$target" ] && [ ! -L "$target" ]; then
      die "Existing directory '$target' is in the way of '$src'"
    fi
    case $rel in
      */*) mkdir -p "$HOME/${rel%/*}" ;;
      *) ;;
    esac
    if [ -L "$target" ]; then
      rm -f "$target"
    fi
    ln -s "$src" "$target"
  done <"$list"
}

[ "$#" -ge 2 ] || die "usage: hmfarm.sh build STORE REL=CONTENT... | switch STORE OLDGEN NEWGEN"
: "${HOME:?}"
cmd=$1
shift
case $cmd in
  build) cmd_build "$@" ;;
  switch)
    [ "$#" -eq 3 ] || die "usage: hmfarm.sh switch STORE OLDGEN NEWGEN"
    store=$1
    list=$store/.list.$$
    trap 'rm -f "$list"' EXIT
    check_gen "$3"
    if [ "$2" != - ]; then
      clean_old "$2" "$3"
    fi
    link_gen "$3"
    ;;
  *) die "unknown command: $cmd" ;;
esac
