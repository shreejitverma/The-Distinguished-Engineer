#!/bin/sh
# Shell-side views of seccomp for the seccomp lab.
#
# usage: seccomp_shell.sh platform
#        seccomp_shell.sh actions
#        seccomp_shell.sh fields
#        seccomp_shell.sh deny-mkdir PROBE DIR
#        seccomp_shell.sh sigsys-status PROBE
#
# platform        does this kernel expose seccomp (its sysctl directory exists)?
# actions         the kernel's ordered list of filter return actions
# fields          this shell's own Seccomp, Seccomp_filters and NoNewPrivs fields, read with `read`
# deny-mkdir      run /bin/mkdir under a filter that denies mkdir(2) and mkdirat(2), then a control
# sigsys-status   the exit status the shell reports for a child killed by SIGSYS

actions_file=/proc/sys/kernel/seccomp/actions_avail

platform() {
  os=$(uname -s)
  if [ -r "$actions_file" ]; then
    printf 'platform=%s seccomp=available\n' "$os"
  else
    printf 'platform=%s seccomp=unavailable\n' "$os"
  fi
}

actions() {
  line=
  if [ -r "$actions_file" ]; then
    read -r line <"$actions_file"
    printf 'actions=%s\n' "$line"
  else
    printf 'actions=unavailable\n'
  fi
}

fields() {
  seccomp=n/a
  filters=n/a
  nnp=n/a
  sep=$(printf ':\t ')
  if [ -r /proc/self/status ]; then
    # Colon, tab and space all separate "Key:<TAB>value", so $value needs no trimming.
    while IFS=$sep read -r key value _rest; do
      case $key in
        Seccomp) seccomp=$value ;;
        Seccomp_filters) filters=$value ;;
        NoNewPrivs) nnp=$value ;;
        *) ;;
      esac
    done </proc/self/status
  fi
  printf 'seccomp=%s filters=%s nnp=%s\n' "$seccomp" "$filters" "$nnp"
}

deny_mkdir() {
  probe=$1
  dir=$2
  /bin/mkdir "$dir/control"
  "$probe" run-deny-mkdir /bin/mkdir "$dir/denied" 2>/dev/null
  status=$?
  if [ -d "$dir/denied" ]; then denied=yes; else denied=no; fi
  if [ -d "$dir/control" ]; then control=yes; else control=no; fi
  printf 'denied: status=%s dir_exists=%s control_exists=%s\n' "$status" "$denied" "$control"
}

sigsys_status() {
  probe=$1
  status=
  # A shell may print "Bad system call" itself; keep it out of the captured output.
  {
    "$probe" die-sigsys
    status=$?
  } 2>/dev/null
  printf 'status=%s\n' "$status"
}

cmd=${1-}
if [ "$#" -gt 0 ]; then shift; fi
case $cmd in
  platform) platform ;;
  actions) actions ;;
  fields) fields ;;
  deny-mkdir) deny_mkdir "$@" ;;
  sigsys-status) sigsys_status "$@" ;;
  *)
    printf 'usage: seccomp_shell.sh platform|actions|fields|deny-mkdir PROBE DIR|sigsys-status PROBE\n' >&2
    exit 64
    ;;
esac
