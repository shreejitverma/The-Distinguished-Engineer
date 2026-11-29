#!/bin/sh
# ns_inner: steps that run INSIDE the namespaces that ns_probe.sh creates, under the system sh.
# Usage: ns_inner.sh MODE [ARG]
# Modes: idmap, unmapped, uts, pid-self, pid-kids, persist DIR, target, mountprop DIR
case ${1-} in
  idmap)
    # Squeeze the column padding the kernel adds to uid_map so the line is comparable.
    map=$(sed 's/^[[:space:]]*//; s/[[:space:]][[:space:]]*/ /g' /proc/self/uid_map)
    uid=$(id -u)
    gid=$(id -g)
    groups_mode=$(cat /proc/self/setgroups)
    printf 'uid=%s gid=%s uid_map=%s setgroups=%s\n' "$uid" "$gid" "$map" "$groups_mode"
    ;;
  unmapped)
    uid=$(id -u)
    gid=$(id -g)
    printf 'uid=%s gid=%s\n' "$uid" "$gid"
    ;;
  uts)
    hostname lab-inner
    name=$(uname -n)
    printf 'inside=%s\n' "$name"
    ;;
  pid-self)
    printf '%s\n' "$$"
    ;;
  pid-kids)
    # External commands, so each one is a fork; the trailing ':' stops sh from exec'ing the last
    # command in place (some shells do), which would hide the second fork.
    /bin/echo first
    /bin/echo second
    :
    ;;
  persist)
    d=$2
    : >"$d/uts-ns"
    unshare --uts="$d/uts-ns" hostname lab-persist || exit 1
    entered=$(nsenter --uts="$d/uts-ns" uname -n)
    outer=$(uname -n)
    printf 'entered=%s\n' "$entered"
    if [ "$outer" = lab-persist ]; then
      echo outer-is-unchanged=no
    else
      echo outer-is-unchanged=yes
    fi
    umount "$d/uts-ns" || exit 1
    if nsenter --uts="$d/uts-ns" true 2>/dev/null; then
      echo after-umount=entered
    else
      echo after-umount=refused
    fi
    ;;
  target)
    # A live process in its own UTS namespace, entered by PID; bounded: it sleeps at most 5 s
    # and is killed before this mode returns.
    unshare --uts sh -c 'hostname lab-target; exec /bin/sleep 5' &
    pid=$!
    got=
    tries=0
    while [ "$tries" -lt 50 ]; do
      got=$(nsenter --target "$pid" --uts uname -n 2>/dev/null)
      [ "$got" = lab-target ] && break
      tries=$((tries + 1))
      /bin/sleep 0.1
    done
    kill "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    printf 'target=%s\n' "$got"
    ;;
  mountprop)
    d=$2
    # class DIR: propagation class of the mount at DIR, read from the optional fields of mountinfo.
    class() {
      awk -v m="$1" '$5 == m {
      c = "private"
      for (i = 7; i <= NF && $i != "-"; i++) {
        if ($i ~ /^shared:/) c = "shared"
        else if ($i ~ /^master:/) c = "slave"
        else if ($i == "unbindable") c = "unbindable"
      }
      print c
    }' /proc/self/mountinfo
    }
    mkdir "$d/m" || exit 1
    mount -t tmpfs none "$d/m" || exit 1
    : >"$d/m/inside-file"
    state=$(class "$d/m")
    printf 'new=%s\n' "$state"
    mount --make-shared "$d/m" || exit 1
    state=$(class "$d/m")
    printf 'made-shared=%s\n' "$state"
    mount --make-slave "$d/m" || exit 1
    state=$(class "$d/m")
    printf 'slave-of-sole-peer=%s\n' "$state"
    listing=$(ls "$d/m")
    printf 'inside=%s\n' "$listing"
    ;;
  *)
    echo "usage: ns_inner.sh MODE [ARG]" >&2
    exit 2
    ;;
esac
