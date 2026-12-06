#!/bin/sh
# mkplist.sh [options] LABEL PROGRAM [ARG...]
# Print a launchd.plist(5) XML property list on stdout; one element per line, so it greps and diffs.
# Options (each maps to the launchd.plist key of the same name):
#   -P PATH   Program (otherwise ProgramArguments alone names the executable)
#   -k        KeepAlive true            -r  RunAtLoad true         -a  AbandonProcessGroup true
#   -i SECS   StartInterval             -t SECS  ThrottleInterval  -x SECS  ExitTimeOut
#   -c SPEC   one StartCalendarInterval dictionary, SPEC = "Minute=30 Hour=2" (repeatable)
#   -e N=V    one EnvironmentVariables entry (repeatable)
#   -w DIR    WorkingDirectory          -o FILE  StandardOutPath   -E FILE  StandardErrorPath
set -eu

# xml_escape TEXT: the text with the three characters XML reserves in element content escaped.
xml_escape() {
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'
}

# key_string KEY VALUE: a <key> element followed by an escaped <string> element.
key_string() {
  esc=$(xml_escape "$2")
  printf '  <key>%s</key>\n  <string>%s</string>\n' "$1" "$esc"
}
key_integer() { printf '  <key>%s</key>\n  <integer>%s</integer>\n' "$1" "$2"; }
key_true() { printf '  <key>%s</key>\n  <true/>\n' "$1"; }

program=
keepalive=
runatload=
abandon=
interval=
throttle=
exit_timeout=
workdir=
outpath=
errpath=
calendar=
envs=
nl='
'
while getopts 'P:kri:t:x:c:e:w:o:E:a' opt; do
  case $opt in
    P) program=$OPTARG ;;
    k) keepalive=1 ;;
    r) runatload=1 ;;
    a) abandon=1 ;;
    i) interval=$OPTARG ;;
    t) throttle=$OPTARG ;;
    x) exit_timeout=$OPTARG ;;
    c) calendar=${calendar:+$calendar$nl}$OPTARG ;;
    e) envs=${envs:+$envs$nl}$OPTARG ;;
    w) workdir=$OPTARG ;;
    o) outpath=$OPTARG ;;
    E) errpath=$OPTARG ;;
    *) exit 2 ;;
  esac
done
shift $((OPTIND - 1))
if [ "$#" -lt 2 ]; then
  echo 'usage: mkplist.sh [options] LABEL PROGRAM [ARG...]' >&2
  exit 2
fi
label=$1
shift

printf '<?xml version="1.0" encoding="UTF-8"?>\n'
printf '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">\n'
printf '<plist version="1.0">\n<dict>\n'
key_string Label "$label"
[ -z "$program" ] || key_string Program "$program"
printf '  <key>ProgramArguments</key>\n  <array>\n'
for arg in "$@"; do
  esc=$(xml_escape "$arg")
  printf '    <string>%s</string>\n' "$esc"
done
printf '  </array>\n'
[ -z "$keepalive" ] || key_true KeepAlive
[ -z "$runatload" ] || key_true RunAtLoad
[ -z "$abandon" ] || key_true AbandonProcessGroup
[ -z "$interval" ] || key_integer StartInterval "$interval"
[ -z "$throttle" ] || key_integer ThrottleInterval "$throttle"
[ -z "$exit_timeout" ] || key_integer ExitTimeOut "$exit_timeout"
[ -z "$workdir" ] || key_string WorkingDirectory "$workdir"
[ -z "$outpath" ] || key_string StandardOutPath "$outpath"
[ -z "$errpath" ] || key_string StandardErrorPath "$errpath"
if [ -n "$calendar" ]; then
  printf '  <key>StartCalendarInterval</key>\n  <array>\n'
  awk '
    {
      print "    <dict>"
      n = split($0, pairs, / +/)
      for (i = 1; i <= n; i++) {
        pair = pairs[i]
        if (pair == "") continue
        eq = index(pair, "=")
        key = eq ? substr(pair, 1, eq - 1) : pair
        value = eq ? substr(pair, eq + 1) : pair
        printf "      <key>%s</key>\n      <integer>%s</integer>\n", key, value
      }
      print "    </dict>"
    }
  ' <<EOF
$calendar
EOF
  printf '  </array>\n'
fi
if [ -n "$envs" ]; then
  printf '  <key>EnvironmentVariables</key>\n  <dict>\n'
  printf '%s\n' "$envs" | while IFS= read -r pair; do
    name=$(xml_escape "${pair%%=*}")
    value=$(xml_escape "${pair#*=}")
    printf '    <key>%s</key>\n    <string>%s</string>\n' "$name" "$value"
  done
  printf '  </dict>\n'
fi
printf '</dict>\n</plist>\n'
