#!/bin/sh
# farm.sh: a minimal symlink-farm installer, modelled on the plan/execute split of GNU Stow.
# Usage: farm.sh [-n] [-a] [-D] STOWDIR TARGET PKG...
#   STOWDIR  directory of packages; it must live below TARGET (for example ~/dotfiles).
#   TARGET   the directory that receives the links (for example ~).
#   -n       simulate: print the plan, change nothing.
#   -a       adopt: move a conflicting regular file into the package, then link it (Stow --adopt).
#   -D       delete: remove the links this tool would have created, nothing else.
# Output, one line per entry: LINK, SKIP, ADOPT, UNLINK, FOREIGN, or CONFLICT, then the relative path.
# Exit status: 0 when the plan had no conflict, 1 when it had one (nothing is modified), 2 on usage errors.
# Simplifications against Stow: no tree folding (only file symlinks, never a directory symlink),
# no ignore lists, no .stow marker files, and a tab or newline in a file name is not supported.
set -u
LC_ALL=C
export LC_ALL

die() {
  printf 'farm: %s\n' "$1" >&2
  exit 2
}

simulate=0
adopt=0
delete=0
while getopts naD opt; do
  case $opt in
    n) simulate=1 ;;
    a) adopt=1 ;;
    D) delete=1 ;;
    *) die 'usage: farm.sh [-n] [-a] [-D] STOWDIR TARGET PKG...' ;;
  esac
done
shift $((OPTIND - 1))
[ "$#" -ge 3 ] || die 'usage: farm.sh [-n] [-a] [-D] STOWDIR TARGET PKG...'

stow_dir=$(cd "$1" && pwd -P) || die "cannot enter stow dir $1"
target=$(cd "$2" && pwd -P) || die "cannot enter target $2"
shift 2
case $stow_dir in
  "$target"/*) stow_rel=${stow_dir#"$target"/} ;;
  *) die 'the stow dir must be below the target' ;;
esac
tab=$(printf '\t')

# updirs REL: print one "../" per directory component of REL (a/b/c prints ../../).
updirs() {
  u_rest=$1
  u_out=
  while :; do
    case $u_rest in
      */*)
        u_rest=${u_rest%/*}
        u_out=$u_out../
        ;;
      *) break ;;
    esac
  done
  printf '%s' "$u_out"
}

# link_text PKG REL: the relative symlink text that Stow would install for REL.
link_text() {
  lt_up=$(updirs "$2")
  printf '%s%s/%s/%s' "$lt_up" "$stow_rel" "$1" "$2"
}

# owned LINKTEXT: succeed when a link text climbs out of its directory and descends into the stow dir.
owned() {
  o_rest=$1
  while :; do
    case $o_rest in
      ../*) o_rest=${o_rest#../} ;;
      *) break ;;
    esac
  done
  case $o_rest in
    "$stow_rel"/*) return 0 ;;
    *) return 1 ;;
  esac
}

# symlink_ancestor REL: print the first proper ancestor of REL below the target that is a symlink.
symlink_ancestor() {
  s_rest=$1
  s_acc=
  while :; do
    case $s_rest in
      */*)
        s_acc=$s_acc${s_rest%%/*}
        s_rest=${s_rest#*/}
        if [ -L "$target/$s_acc" ]; then
          printf '%s\n' "$s_acc"
          return 0
        fi
        s_acc=$s_acc/
        ;;
      *) return 1 ;;
    esac
  done
}

# list_pkg PKG: print every non-directory below the package, relative, sorted, skipping .git.
list_pkg() {
  (cd "$stow_dir/$1" && find . -name .git -prune -o ! -name . ! -type d -print) | sed 's|^\./||' | sort
}

# Plan records are "ACTION<TAB>PKG<TAB>REL<TAB>DETAIL" lines in $plan.
plan=
conflicts=0

# add_plan ACTION PKG REL [DETAIL]
add_plan() {
  plan=$plan$1$tab$2$tab$3$tab${4-}'
'
  case $1 in
    CONFLICT) conflicts=$((conflicts + 1)) ;;
    *) ;;
  esac
}

plan_stow() {
  p_pkg=$1
  p_rel=$2
  p_dest=$target/$p_rel
  p_want=$(link_text "$p_pkg" "$p_rel")
  if p_anc=$(symlink_ancestor "$p_rel"); then
    add_plan CONFLICT "$p_pkg" "$p_rel" "ancestor $p_anc is a symlink, so a write would land in its target"
  elif [ -L "$p_dest" ]; then
    p_have=$(readlink "$p_dest")
    if [ "$p_have" = "$p_want" ]; then
      add_plan SKIP "$p_pkg" "$p_rel"
    elif owned "$p_have"; then
      add_plan CONFLICT "$p_pkg" "$p_rel" "owned by another package ($p_have)"
    else
      add_plan CONFLICT "$p_pkg" "$p_rel" "existing symlink is not owned ($p_have)"
    fi
  elif [ -d "$p_dest" ]; then
    add_plan CONFLICT "$p_pkg" "$p_rel" 'a directory is in the way'
  elif [ -e "$p_dest" ]; then
    if [ "$adopt" -eq 1 ]; then
      add_plan ADOPT "$p_pkg" "$p_rel"
    else
      add_plan CONFLICT "$p_pkg" "$p_rel" 'a regular file is in the way'
    fi
  else
    add_plan LINK "$p_pkg" "$p_rel"
  fi
}

plan_unstow() {
  p_pkg=$1
  p_rel=$2
  p_dest=$target/$p_rel
  p_want=$(link_text "$p_pkg" "$p_rel")
  p_have=
  if [ -L "$p_dest" ]; then
    p_have=$(readlink "$p_dest")
  fi
  if [ -L "$p_dest" ] && [ "$p_have" = "$p_want" ]; then
    add_plan UNLINK "$p_pkg" "$p_rel"
  elif [ -e "$p_dest" ] || [ -L "$p_dest" ]; then
    add_plan FOREIGN "$p_pkg" "$p_rel"
  else
    add_plan SKIP "$p_pkg" "$p_rel"
  fi
}

# Phase 1: read every package and decide every action before touching the target.
for pkg in "$@"; do
  [ -d "$stow_dir/$pkg" ] || die "no such package: $pkg"
  entries=$(list_pkg "$pkg") || die 'cannot list the package'
  while IFS= read -r rel; do
    [ -n "$rel" ] || continue
    if [ "$delete" -eq 1 ]; then
      plan_unstow "$pkg" "$rel"
    else
      plan_stow "$pkg" "$rel"
    fi
  done <<EOF
$entries
EOF
done

# Show the plan. Any conflict stops everything before the first change.
printf '%s' "$plan" | while IFS=$tab read -r act unused rel detail; do
  printf '%s %s%s\n' "$act" "$rel" "${detail:+: $detail}"
done
if [ "$conflicts" -gt 0 ]; then
  printf 'farm: %d conflict(s), nothing was changed\n' "$conflicts" >&2
  exit 1
fi
[ "$simulate" -eq 0 ] || exit 0

# Phase 2: execute.
# shellcheck disable=SC2034 # the detail field is read only to skip it
while IFS=$tab read -r act pkg rel unused; do
  [ -n "$act" ] || continue
  dest=$target/$rel
  case $act in
    LINK)
      want=$(link_text "$pkg" "$rel")
      mkdir -p "${dest%/*}"
      ln -s "$want" "$dest"
      ;;
    ADOPT)
      want=$(link_text "$pkg" "$rel")
      mv -f "$dest" "$stow_dir/$pkg/$rel"
      ln -s "$want" "$dest"
      ;;
    UNLINK) rm -f "$dest" ;;
    *) ;;
  esac
done <<EOF
$plan
EOF
