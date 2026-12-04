#!/bin/sh
# fakedpkg.sh: a MODEL of the maintainer-script call sequence of dpkg (Debian Policy 6.5 - 6.8).
# It is not dpkg: it keeps one package named "hello", copies files, and replays the documented
# script arguments and error unwinds so a test can assert the order.
#
# Usage: fakedpkg.sh ROOT unpack PKGDIR | configure | install PKGDIR | remove | purge
#   PKGDIR holds: version, optional preinst/postinst/prerm/postrm, optional files/ tree.
#   ROOT   is the target tree; scripts get DPKG_ROOT=ROOT (like --force-script-chrootless).
#   FAKEDPKG_SHELL    shell that runs each script (default: sh); split on spaces.
#   FAKEDPKG_FAIL     words "LABEL-script:ACTION" (for example "old-prerm:upgrade") that make
#                     that call fail without running the script, to exercise the error unwind.
# Every call is appended to ROOT/var/lib/fakedpkg/trace as "[old-|new-]script arg..."
# (an empty argument prints as ''); a missing script counts as success and is not traced.
set -u

root=$1
cmd=$2
shift 2
state=$root/var/lib/fakedpkg
mkdir -p "$state/info"

die() {
  printf 'fakedpkg: %s\n' "$*" >&2
  exit 1
}

get() { # get FILE DEFAULT: print the file's first line, or DEFAULT
  if [ -f "$state/$1" ]; then
    read -r _v <"$state/$1" || true
    printf '%s\n' "${_v-}"
  else
    printf '%s\n' "$2"
  fi
}

setstatus() { printf '%s\n' "$1" >"$state/status"; }

# run LABEL SRCDIR SCRIPT ARG...: trace, maybe inject a failure, else run the script.
run() {
  label=$1
  src=$2
  name=$3
  shift 3
  [ -f "$src/$name" ] || return 0
  line=${label:+$label-}$name
  key=$line:$1
  for a in "$@"; do
    case $a in
      '') line="$line ''" ;;
      *) line="$line $a" ;;
    esac
  done
  printf '%s\n' "$line" >>"$state/trace"
  case " ${FAKEDPKG_FAIL-} " in
    *" $key "*) return 1 ;;
    *) ;;
  esac
  # The shell word list is deliberate: FAKEDPKG_SHELL may be "busybox ash".
  # shellcheck disable=SC2086,SC2248 # intentional word splitting of the shell command
  env DPKG_ROOT="$root" DPKG_MAINTSCRIPT_PACKAGE=hello DPKG_MAINTSCRIPT_NAME="$name" \
    ${FAKEDPKG_SHELL:-sh} "$src/$name" "$@"
}

install_files() { # install_files PKGDIR: copy files/ into ROOT and record the list
  : >"$state/files.new"
  if [ -d "$1/files" ]; then
    (cd "$1/files" && find . -type f | sed 's|^\./||' | sort) >"$state/files.new"
    (cd "$1/files" && tar cf - .) | (cd "$root" && tar xf -)
  fi
}

remove_old_files() { # remove_old_files KEEPLIST: delete files listed in files but not in KEEPLIST
  [ -f "$state/files" ] || return 0
  while IFS= read -r f; do
    if [ -f "$1" ] && grep -qxF "$f" "$1"; then
      continue
    fi
    rm -f "$root/$f"
  done <"$state/files"
}

do_unpack() {
  newdir=$1
  [ -f "$newdir/version" ] || die "no version in $newdir"
  read -r newv <"$newdir/version"
  pst=$(get status not-installed)
  oldv=$(get version '')
  case $pst in
    installed | half-configured)
      # Upgrade: Policy 6.6.
      if ! run old "$state/info" prerm upgrade "$newv"; then
        if ! run new "$newdir" prerm failed-upgrade "$oldv" "$newv"; then
          if run old "$state/info" postinst abort-upgrade "$newv"; then setstatus installed; else setstatus half-configured; fi
          die "prerm upgrade failed"
        fi
      fi
      if ! run new "$newdir" preinst upgrade "$oldv" "$newv"; then
        if run new "$newdir" postrm abort-upgrade "$oldv" "$newv"; then
          if run old "$state/info" postinst abort-upgrade "$newv"; then setstatus installed; else setstatus unpacked; fi
        else
          setstatus half-installed
        fi
        die "preinst upgrade failed"
      fi
      setstatus half-installed
      install_files "$newdir"
      if ! run old "$state/info" postrm upgrade "$newv"; then
        if ! run new "$newdir" postrm failed-upgrade "$oldv" "$newv"; then
          if run old "$state/info" preinst abort-upgrade "$newv" \
            && run new "$newdir" postrm abort-upgrade "$oldv" "$newv" \
            && run old "$state/info" postinst abort-upgrade "$newv"; then
            setstatus unpacked
          fi
          die "postrm upgrade failed"
        fi
      fi
      # Point of no return: old-only files go, the new file list and scripts replace the old.
      remove_old_files "$state/files.new"
      ;;
    not-installed | config-files)
      # The versions go in the positional parameters, not a split string, because native zsh does not
      # split; ${1+"$@"} because posh aborts on an empty "$@" under set -u.
      if [ "$pst" = config-files ]; then
        set -- "$oldv" "$newv"
      else
        set --
      fi
      if ! run new "$newdir" preinst install ${1+"$@"}; then
        if run new "$newdir" postrm abort-install ${1+"$@"}; then :; else setstatus half-installed; fi
        die "preinst install failed"
      fi
      install_files "$newdir"
      ;;
    *) die "cannot unpack from status $pst" ;;
  esac
  mv "$state/files.new" "$state/files"
  rm -f "$state/info/preinst" "$state/info/postinst" "$state/info/prerm" "$state/info/postrm"
  for s in preinst postinst prerm postrm; do
    if [ -f "$newdir/$s" ]; then cp "$newdir/$s" "$state/info/$s"; fi
  done
  printf '%s\n' "$newv" >"$state/version"
  setstatus unpacked
}

do_configure() {
  pst=$(get status not-installed)
  case $pst in
    unpacked | half-configured) ;;
    *) die "package is $pst, cannot configure" ;;
  esac
  setstatus half-configured
  # No unwind after a configure failure (Policy 6.7): the package stays half-configured.
  last=$(get configversion '')
  if run '' "$state/info" postinst configure "$last"; then
    get version '' >"$state/configversion"
    setstatus installed
  else
    die "postinst configure failed"
  fi
}

do_remove() {
  pst=$(get status not-installed)
  case $pst in
    installed | half-configured) ;;
    *) die "package is $pst, cannot remove" ;;
  esac
  if ! run '' "$state/info" prerm remove; then
    run '' "$state/info" postinst abort-remove || true
    die "prerm remove failed"
  fi
  while IFS= read -r f; do rm -f "$root/$f"; done <"$state/files"
  : >"$state/files"
  if ! run '' "$state/info" postrm remove; then
    setstatus half-installed
    die "postrm remove failed"
  fi
  # A package with no postrm and no conffiles is purged by a plain remove (Policy 6.8).
  if [ -f "$state/info/postrm" ]; then
    setstatus config-files
  else
    setstatus not-installed
  fi
  rm -f "$state/info/preinst" "$state/info/postinst" "$state/info/prerm"
}

do_purge() {
  pst=$(get status not-installed)
  case $pst in
    installed | half-configured) do_remove ;;
    *) ;;
  esac
  pst=$(get status not-installed)
  case $pst in
    config-files)
      if ! run '' "$state/info" postrm purge; then die "postrm purge failed"; fi
      rm -f "$state/info/postrm" "$state/configversion" "$state/version"
      setstatus not-installed
      ;;
    not-installed) ;;
    *) die "cannot purge from status $pst" ;;
  esac
}

case $cmd in
  unpack) do_unpack "$1" ;;
  configure) do_configure ;;
  install)
    do_unpack "$1"
    do_configure
    ;;
  remove) do_remove ;;
  purge) do_purge ;;
  *) die "unknown command $cmd" ;;
esac
