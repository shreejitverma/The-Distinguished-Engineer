#!/bin/sh
# sysv-to-unit.sh [--rcd DIR]... SCRIPT
#
# A model of what systemd-sysv-generator (v259, src/sysv-generator/sysv-generator.c, removed in
# v260) wrote for one init script: load_sysv() reads the LSB block and the Red Hat "pidfile:"
# and "description:" lines, handle_provides() and handle_dependencies() map facilities to
# targets, and generate_unit_file() prints the wrapper service.
# Simplified: unit-name mangling is reduced to appending ".service", and the S-link priority
# ordering between scripts without LSB headers (fix_order) is not modelled.
# Each --rcd DIR is an rcN.d-style tree root: DIR/rc1.d .. DIR/rc5.d are scanned for S links.

# Native zsh neither splits unquoted expansions nor tolerates an unmatched glob; sh mode fixes both.
if [ -n "${ZSH_VERSION-}" ]; then
  emulate -R sh
fi

LC_ALL=C
export LC_ALL

rcds=
while [ "${1-}" = --rcd ]; do
  rcds="$rcds ${2-}"
  shift 2
done
script=${1-}
if [ -z "$script" ] || [ ! -f "$script" ]; then
  echo "Usage: $0 [--rcd DIR]... SCRIPT" >&2
  exit 1
fi
name=${script##*/}
name=${name%.sh}
tab=$(printf '\t')

before=
after=
wants=
wanted_by=
pid_file=
has_lsb=0
reload=0
short_desc=
long_desc=
chk_desc=

# add_list VAR WORD: append WORD to the space-separated list in VAR unless it is already there.
add_list() {
  cur=
  eval "cur=\${$1}"
  case " $cur " in
    *" $2 "*) ;;
    *) eval "$1=\"\$$1 \$2\"" ;;
  esac
}

# strip TEXT: print TEXT without leading and trailing white space.
strip() {
  printf '%s\n' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}

lower() {
  printf '%s\n' "$1" | tr '[:upper:]' '[:lower:]'
}

# facility WORD: print the unit a LSB facility or service name maps to, or nothing for none.
facility() {
  f=${1#\$}
  case $f in
    local_fs | syslog) return 0 ;;
    network) echo network-online.target ;;
    named) echo nss-lookup.target ;;
    portmap) echo rpcbind.target ;;
    remote_fs) echo remote-fs.target ;;
    time) echo time-sync.target ;;
    *)
      case $1 in
        '$'*) echo "$f.target" ;;
        *)
          f=${f%.sh}
          if [ "$f" = "$name" ]; then return 0; fi
          echo "$f.service"
          ;;
      esac
      ;;
  esac
}

# do_provides TEXT: the Provides line; target facilities are pulled in and ordered after us.
do_provides() {
  set -f
  # shellcheck disable=SC2086,SC2248 # splitting the facility list into words is the point
  for w in $1; do
    m=$(facility "$w")
    case $m in
      *.target)
        add_list before "$m"
        add_list wants "$m"
        if [ "$m" = network-online.target ]; then
          add_list before network.target
          add_list wants network.target
        fi
        ;;
      *) ;;
    esac
  done
  set +f
}

# do_deps KIND TEXT: Required-Start, Should-Start, X-Start-Before or X-Start-After.
do_deps() {
  set -f
  # shellcheck disable=SC2086,SC2248 # splitting the facility list into words is the point
  for w in $2; do
    m=$(facility "$w")
    [ -n "$m" ] || continue
    case $1 in
      x-start-before) add_list before "$m" ;;
      *)
        add_list after "$m"
        if [ "$m" = network-online.target ]; then
          add_list wants "$m"
        fi
        ;;
    esac
  done
  set +f
}

state=normal
while IFS= read -r line || [ -n "$line" ]; do
  case $line in
    '#'*) ;;
    *)
      # reload heuristic: a "usage" line that lists the reload action
      low=$(lower "$line")
      case $low in
        *usage*)
          case $low in
            *'{reload|'* | *'{reload}'* | *'{reload"'* | *'|reload|'* | *'|reload}'* | *'|reload"'*) reload=1 ;;
            *) ;;
          esac
          ;;
        *) ;;
      esac
      continue
      ;;
  esac
  if [ "$state" = normal ] && [ "$line" = "### BEGIN INIT INFO" ]; then
    state=lsb
    has_lsb=1
    continue
  fi
  if [ "$state" != normal ] && [ "$line" = "### END INIT INFO" ]; then
    state=normal
    continue
  fi
  t=$(strip "${line#?}")
  low=$(lower "$t")
  if [ "$state" = normal ]; then
    case $low in
      pidfile:*)
        fn=$(strip "${t#*:}")
        case $fn in
          /*) pid_file=$fn ;;
          *) ;;
        esac
        ;;
      description:*) chk_desc=$(strip "${t#*:}") ;;
      *) ;;
    esac
    continue
  fi
  case $low in
    provides:*)
      state=lsb
      do_provides "${t#*:}"
      ;;
    required-start:* | should-start:* | x-start-after:*)
      state=lsb
      do_deps start "${t#*:}"
      ;;
    x-start-before:*)
      state=lsb
      do_deps x-start-before "${t#*:}"
      ;;
    short-description:*)
      state=lsb
      short_desc=$(strip "${t#*:}")
      ;;
    description:*)
      state=lsb_description
      long_desc=$(strip "${t#*:}")
      ;;
    *)
      if [ "$state" = lsb_description ]; then
        case $line in
          "#$tab"* | "#  "*) long_desc="$long_desc $t" ;;
          *) state=lsb ;;
        esac
      fi
      ;;
  esac
done <"$script"

# S links in rc1.d..rc5.d decide which targets want the service; Default-Start is ignored.
for root in $rcds; do
  for pair in rc1.d:rescue.target rc2.d:multi-user.target rc3.d:multi-user.target rc4.d:multi-user.target rc5.d:graphical.target; do
    rcdir=$root/${pair%%:*}
    target=${pair#*:}
    for l in "$rcdir"/S[0-9][0-9]*; do
      [ -e "$l" ] || [ -L "$l" ] || continue
      linkname=${l##*/}
      linkname=${linkname#S??}
      if [ "$linkname" = "$name" ] || [ "$linkname" = "$name.sh" ]; then
        add_list before "$target"
        add_list wanted_by "$target"
      fi
    done
  done
done

desc=
if [ -n "$short_desc" ]; then
  desc=$short_desc
elif [ -n "$chk_desc" ]; then
  desc=$chk_desc
elif [ -n "$long_desc" ]; then
  desc=$long_desc
fi
if [ -n "$desc" ]; then
  if [ "$has_lsb" -eq 1 ]; then desc="LSB: $desc"; else desc="SYSV: $desc"; fi
fi

echo "# Automatically generated by systemd-sysv-generator (lab model)"
echo
echo "[Unit]"
echo "Documentation=man:systemd-sysv-generator(8)"
echo "SourcePath=$script"
if [ -n "$desc" ]; then echo "Description=$desc"; fi
for u in $before; do echo "Before=$u"; done
for u in $after; do echo "After=$u"; done
for u in $wants; do echo "Wants=$u"; done
echo
echo "[Service]"
echo "Type=forking"
echo "Restart=no"
echo "TimeoutSec=5min"
echo "IgnoreSIGPIPE=no"
echo "KillMode=process"
echo "GuessMainPID=no"
if [ -n "$pid_file" ]; then
  echo "RemainAfterExit=no"
  echo "PIDFile=$pid_file"
else
  echo "RemainAfterExit=yes"
fi
if [ "$has_lsb" -eq 1 ]; then echo "SuccessExitStatus=5 6"; fi
echo "ExecStart=$script start"
echo "ExecStop=$script stop"
if [ "$reload" -eq 1 ]; then echo "ExecReload=$script reload"; fi
for u in $wanted_by; do echo "WantedBy=$u"; done
