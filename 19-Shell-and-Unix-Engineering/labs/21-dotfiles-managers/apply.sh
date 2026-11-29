#!/bin/sh
# apply.sh: a minimal "source state -> target state" applier, modelled on chezmoi's copy-based design.
# Usage: apply.sh [-n] [-f] -s STATEFILE SRC DEST
#        apply.sh decode file|dir|symlink NAME
#   SRC    source directory; names carry attributes: dot_ (leading dot), private_ (no group or world bits),
#          executable_ (execute bits), symlink_ (the file content is the link text). Names that start with
#          a dot, such as .git, are ignored, as chezmoi ignores them.
#   DEST   destination directory (for example ~).
#   -s     a state file that remembers the checksum this tool last wrote for each target.
#   -n     simulate: print the actions, change nothing.
#   -f     overwrite a target that changed since the last apply instead of reporting DRIFT.
# Output, one line per target: MKDIR, WRITE, LINK, CHMOD, OK, DRIFT, or CONFLICT, then the target path.
# The last line is "changed=N drift=M". Exit status: 0 when nothing drifted or conflicted, 1 otherwise.
# Simplifications against chezmoi: no templates, no encryption, no scripts, no run_once state,
# a POSIX cksum instead of SHA-256, and a tab or newline in a name is not supported.
set -u
LC_ALL=C
export LC_ALL

tab=$(printf '\t')

die() {
  printf 'apply: %s\n' "$1" >&2
  exit 2
}

# decode KIND NAME: set d_name, d_mode (octal), and d_kind from a source-state name.
# The prefix order is the one chezmoi documents: symlink_, then private_, then executable_, then dot_.
decode() {
  d_kind=$1
  d_name=$2
  d_private=0
  d_exec=0
  case $d_kind in
    file)
      case $d_name in
        symlink_*)
          d_kind=symlink
          d_name=${d_name#symlink_}
          ;;
        *) ;;
      esac
      ;;
    *) ;;
  esac
  case $d_name in
    private_*)
      d_private=1
      d_name=${d_name#private_}
      ;;
    *) ;;
  esac
  case $d_name in
    executable_*)
      d_exec=1
      d_name=${d_name#executable_}
      ;;
    *) ;;
  esac
  case $d_name in
    dot_*) d_name=.${d_name#dot_} ;;
    *) ;;
  esac
  case $d_kind in
    dir) d_mode=755 ;;
    *) d_mode=644 ;;
  esac
  if [ "$d_private" -eq 1 ]; then
    case $d_kind in
      dir) d_mode=700 ;;
      *) d_mode=600 ;;
    esac
  fi
  if [ "$d_exec" -eq 1 ] && [ "$d_kind" = file ]; then
    if [ "$d_private" -eq 1 ]; then d_mode=700; else d_mode=755; fi
  fi
}

if [ "${1-}" = decode ]; then
  [ "$#" -eq 3 ] || die 'usage: apply.sh decode file|dir|symlink NAME'
  decode "$2" "$3"
  printf '%s %s %s\n' "$d_name" "$d_mode" "$d_kind"
  exit 0
fi

simulate=0
force=0
state=
while getopts nfs: opt; do
  case $opt in
    n) simulate=1 ;;
    f) force=1 ;;
    s) state=$OPTARG ;;
    *) die 'usage: apply.sh [-n] [-f] -s STATEFILE SRC DEST' ;;
  esac
done
shift $((OPTIND - 1))
[ "$#" -eq 2 ] && [ -n "$state" ] || die 'usage: apply.sh [-n] [-f] -s STATEFILE SRC DEST'
src=$(cd "$1" && pwd -P) || die "cannot enter source $1"
dest=$(cd "$2" && pwd -P) || die "cannot enter destination $2"
[ -f "$state" ] || : >"$state" || die "cannot create state file $state"

# mode_of FILE: print the octal permission bits of FILE from `ls -ld` (POSIX has no stat utility).
mode_of() {
  m_long=$(ls -ld "$1")
  m_sym=${m_long%% *}
  m_sym=${m_sym#?}
  m_out=
  m_n=0
  while [ "$m_n" -lt 3 ]; do
    m_trip=${m_sym%"${m_sym#???}"}
    m_sym=${m_sym#???}
    case $m_trip in
      ---) m_out=${m_out}0 ;;
      --x) m_out=${m_out}1 ;;
      -w-) m_out=${m_out}2 ;;
      -wx) m_out=${m_out}3 ;;
      r--) m_out=${m_out}4 ;;
      r-x) m_out=${m_out}5 ;;
      rw-) m_out=${m_out}6 ;;
      rwx) m_out=${m_out}7 ;;
      *) m_out=$m_out'?' ;;
    esac
    m_n=$((m_n + 1))
  done
  printf '%s' "$m_out"
}

# state_lookup REL: print the "crc size" recorded for REL, or fail.
state_lookup() {
  while IFS=$tab read -r s_key s_val; do
    if [ "$s_key" = "$1" ]; then
      printf '%s' "$s_val"
      return 0
    fi
  done <"$state"
  return 1
}

changed=0
drift=0
newstate=

# record REL FILE: remember what the destination file holds now.
record() {
  newstate=$newstate$1$tab$(cksum <"$2")'
'
}

# keep REL: carry the old state entry (if any) forward unchanged, so drift is reported again next time.
keep() {
  if k_old=$(state_lookup "$1"); then
    newstate=$newstate$1$tab$k_old'
'
  fi
}

# put_file SRCFILE DESTFILE MODE: write through a private temp file and rename(2) it into place.
put_file() {
  pf_tmp=$2.apply.$$
  (
    umask 077
    cat "$1" >"$pf_tmp"
  ) || return 1
  chmod "$3" "$pf_tmp" && mv -f "$pf_tmp" "$2"
}

# apply_dir REL MODE
apply_dir() {
  a_path=$dest/$1
  if [ -L "$a_path" ] || { [ -e "$a_path" ] && [ ! -d "$a_path" ]; }; then
    printf 'CONFLICT %s\n' "$1"
    drift=$((drift + 1))
  elif [ ! -d "$a_path" ]; then
    printf 'MKDIR %s %s\n' "$1" "$2"
    changed=$((changed + 1))
    if [ "$simulate" -eq 0 ]; then
      mkdir "$a_path" && chmod "$2" "$a_path"
    fi
  else
    a_mode=$(mode_of "$a_path")
    if [ "$a_mode" != "$2" ]; then
      printf 'CHMOD %s %s\n' "$1" "$2"
      changed=$((changed + 1))
      [ "$simulate" -eq 1 ] || chmod "$2" "$a_path"
    else
      printf 'OK %s\n' "$1"
    fi
  fi
}

# apply_file SRCFILE REL MODE
apply_file() {
  a_path=$dest/$2
  if [ -d "$a_path" ] || [ -L "$a_path" ]; then
    printf 'CONFLICT %s\n' "$2"
    drift=$((drift + 1))
    return 0
  fi
  a_want=$(cksum <"$1")
  if [ ! -e "$a_path" ]; then
    printf 'WRITE %s %s\n' "$2" "$3"
    changed=$((changed + 1))
    [ "$simulate" -eq 1 ] || put_file "$1" "$a_path" "$3" || die "cannot write $a_path"
  else
    a_have=$(cksum <"$a_path")
    a_mode=$(mode_of "$a_path")
    a_rec=$(state_lookup "$2" || true)
    if [ "$a_want" = "$a_have" ]; then
      if [ "$a_mode" = "$3" ]; then
        printf 'OK %s\n' "$2"
      else
        printf 'CHMOD %s %s\n' "$2" "$3"
        changed=$((changed + 1))
        [ "$simulate" -eq 1 ] || chmod "$3" "$a_path"
      fi
    elif [ "$force" -eq 0 ] && [ "$a_rec" != "$a_have" ]; then
      printf 'DRIFT %s\n' "$2"
      drift=$((drift + 1))
      keep "$2"
      return 0
    else
      printf 'WRITE %s %s\n' "$2" "$3"
      changed=$((changed + 1))
      [ "$simulate" -eq 1 ] || put_file "$1" "$a_path" "$3" || die "cannot write $a_path"
    fi
  fi
  if [ -e "$a_path" ]; then
    record "$2" "$a_path"
  fi
  return 0
}

# apply_link LINKTEXT REL
apply_link() {
  a_path=$dest/$2
  a_have=
  if [ -L "$a_path" ]; then
    a_have=$(readlink "$a_path")
  fi
  if [ -L "$a_path" ] && [ "$a_have" = "$1" ]; then
    printf 'OK %s\n' "$2"
  elif [ -e "$a_path" ] && [ ! -L "$a_path" ]; then
    printf 'CONFLICT %s\n' "$2"
    drift=$((drift + 1))
  else
    printf 'LINK %s\n' "$2"
    changed=$((changed + 1))
    if [ "$simulate" -eq 0 ]; then
      # POSIX sh has no atomic symlink replacement: ln -sf would descend into a link to a directory.
      rm -f "$a_path" && ln -s "$1" "$a_path"
    fi
  fi
}

# decode_path REL KIND: set t_rel and t_mode, decoding every path component.
decode_path() {
  dp_rest=$1
  t_rel=
  while :; do
    case $dp_rest in
      */*)
        decode dir "${dp_rest%%/*}"
        t_rel=$t_rel$d_name/
        dp_rest=${dp_rest#*/}
        ;;
      *)
        decode "$2" "$dp_rest"
        t_rel=$t_rel$d_name
        t_mode=$d_mode
        t_kind=$d_kind
        break
        ;;
    esac
  done
}

entries=$(cd "$src" && find . ! -name . -name '.*' -prune -o ! -name . -print | sed 's|^\./||' | sort)
while IFS= read -r rel; do
  [ -n "$rel" ] || continue
  if [ -d "$src/$rel" ]; then
    decode_path "$rel" dir
    apply_dir "$t_rel" "$t_mode"
  else
    decode_path "$rel" file
    case $t_kind in
      symlink)
        link_value=$(cat "$src/$rel")
        apply_link "$link_value" "$t_rel"
        ;;
      *) apply_file "$src/$rel" "$t_rel" "$t_mode" ;;
    esac
  fi
done <<EOF
$entries
EOF

if [ "$simulate" -eq 0 ]; then
  if printf '%s' "$newstate" >"$state.apply.$$"; then
    mv -f "$state.apply.$$" "$state" || die 'cannot save the state file'
  else
    die 'cannot save the state file'
  fi
fi
printf 'changed=%d drift=%d\n' "$changed" "$drift"
[ "$drift" -eq 0 ]
