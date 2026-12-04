#!/bin/sh
# live-probe: report the module and kernel-log state of this machine, or "platform=not-linux".
# shellcheck disable=SC2312 # each substitution below has its own || fallback to the word absent
# Usage: live-probe.sh
os=$(uname -s) || exit 1
if [ "$os" != Linux ]; then
  echo platform=not-linux
  exit 0
fi
echo platform=linux
printf 'modules_disabled=%s\n' "$(cat /proc/sys/kernel/modules_disabled 2>/dev/null || echo absent)"
printf 'dmesg_restrict=%s\n' "$(cat /proc/sys/kernel/dmesg_restrict 2>/dev/null || echo absent)"
printf 'printk=%s\n' "$(tr '\t' ' ' </proc/sys/kernel/printk 2>/dev/null || echo absent)"
printf 'tainted=%s\n' "$(cat /proc/sys/kernel/tainted 2>/dev/null || echo absent)"
# A container may have no /dev/kmsg at all. The open runs in a subshell because a failed redirection
# on the special built-in : exits a POSIX shell (dash, posh); 2>/dev/null comes first so it hides the error.
if [ ! -e /dev/kmsg ]; then
  echo kmsg=absent
elif (: </dev/kmsg) 2>/dev/null; then
  echo kmsg=open-ok
else
  echo kmsg=open-denied
fi
n=0
missing=0
if [ -r /proc/modules ]; then
  while read -r name _rest; do
    n=$((n + 1))
    [ -d "/sys/module/$name" ] || missing=$((missing + 1))
  done </proc/modules
fi
echo "modules=$n"
echo "modules_without_sysfs_dir=$missing"
