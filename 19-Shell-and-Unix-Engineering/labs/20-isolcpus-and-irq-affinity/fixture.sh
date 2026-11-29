#!/bin/sh
# fixture.sh DIR [leaky|clean]: build a small fake procfs and sysfs tree for irqtool.sh.
#
# The machine has 8 CPUs; CPUs 2-7 are isolated and 0-1 are housekeeping.
# "leaky" is a host where isolcpus was set at boot and nothing else was done about interrupts:
#   irq 0   timer         0   cannot be moved, already on a housekeeping CPU
#   irq 24  eth0-TxRx-0   movable, effective CPU 3 (isolated)       -> LEAK
#   irq 25  nvme0q1       managed (read-only), effective CPU 2      -> STUCK
#   irq 26  nvme0q2       managed (read-only), effective CPU 1      -> OK
#   irq 27  ens5-rx-1     movable, mask 0-7 but effective CPU 0     -> WIDE
#   irq 28  mlx5_comp1    movable, mask 0-1                         -> OK
# "clean" is the same host after the fixes: every effective CPU is a housekeeping CPU.
# The interrupts file is a snapshot and interrupts.after is the same host ten seconds later.

set -e
[ "$#" -ge 1 ] || {
  echo "usage: fixture.sh DIR [leaky|clean]" >&2
  exit 2
}
root=$1
kind=${2-leaky}
case $kind in
  leaky | clean) ;;
  *)
    echo "fixture.sh: unknown kind $kind" >&2
    exit 2
    ;;
esac

# put FILE TEXT: write TEXT and a newline to FILE, creating its directory.
put() {
  mkdir -p "${1%/*}"
  printf '%s\n' "$2" >"$1"
}

# mkirq N SMP EFF MODE: one /proc/irq/N directory; MODE is the mode of smp_affinity_list (644 movable, 444 not).
mkirq() {
  put "$root/proc/irq/$1/smp_affinity_list" "$2"
  put "$root/proc/irq/$1/effective_affinity_list" "$3"
  chmod "$4" "$root/proc/irq/$1/smp_affinity_list"
  chmod 444 "$root/proc/irq/$1/effective_affinity_list"
}

mkdir -p "$root"
if [ "$kind" = leaky ]; then
  put "$root/proc/cmdline" "BOOT_IMAGE=/vmlinuz-6.8 root=/dev/sda1 ro quiet isolcpus=managed_irq,domain,2-7 nohz_full=2-7 rcu_nocbs=2-7"
  put "$root/proc/irq/default_smp_affinity" "ff"
  mkirq 0 0 0 444
  mkirq 24 0-7 3 644
  mkirq 25 2-3 2 444
  mkirq 26 0-7 1 444
  mkirq 27 0-7 0 644
  mkirq 28 0-1 1 644
else
  put "$root/proc/cmdline" "BOOT_IMAGE=/vmlinuz-6.8 root=/dev/sda1 ro quiet isolcpus=managed_irq,domain,2-7 nohz_full=2-7 rcu_nocbs=2-7 irqaffinity=0-1"
  put "$root/proc/irq/default_smp_affinity" "03"
  mkirq 0 0 0 444
  mkirq 24 0-1 0 644
  mkirq 25 0-1 1 444
  mkirq 26 0-1 0 444
  mkirq 27 0-1 1 644
  mkirq 28 0-1 1 644
fi
put "$root/sys/devices/system/cpu/possible" "0-7"
put "$root/sys/devices/system/cpu/online" "0-7"
put "$root/sys/devices/system/cpu/isolated" "2-7"
put "$root/sys/devices/system/cpu/nohz_full" "2-7"

cat >"$root/proc/interrupts" <<'EOF'
           CPU0       CPU1       CPU2       CPU3       CPU4       CPU5       CPU6       CPU7
  0:         10          0          0          0          0          0          0          0   IO-APIC   2-edge      timer
 24:       5000        900       1200       3400          0          0          0          0   PCI-MSIX-0000:3b:00.0   0-edge      eth0-TxRx-0
 25:          0          0       3000          0          0          0          0          0   PCI-MSIX-0000:3c:00.0   1-edge      nvme0q1
 26:          0       2000          0          0          0          0          0          0   PCI-MSIX-0000:3c:00.0   2-edge      nvme0q2
 27:       7000          0          0          0          0          0          0          0   PCI-MSIX-0000:3d:00.0   1-edge      ens5-rx-1
 28:          0       4100          0          0          0          0          0          0   PCI-MSIX-0000:3e:00.0   1-edge      mlx5_comp1
NMI:          0          0          0          0          0          0          0          0   Non-maskable interrupts
LOC:     100000     100000       5000       5000       5000       5000       5000       5000   Local timer interrupts
RES:        200        200         40         40         40         40         40         40   Rescheduling interrupts
CAL:        100        100         10         10         10         10         10         10   Function call interrupts
TLB:         50         50          5          5          5          5          5          5   TLB shootdowns
ERR:          0
MIS:          0
EOF

cat >"$root/proc/interrupts.after" <<'EOF'
           CPU0       CPU1       CPU2       CPU3       CPU4       CPU5       CPU6       CPU7
  0:         10          0          0          0          0          0          0          0   IO-APIC   2-edge      timer
 24:       5500        950       1200       3600          0          0          0          0   PCI-MSIX-0000:3b:00.0   0-edge      eth0-TxRx-0
 25:          0          0       3050          0          0          0          0          0   PCI-MSIX-0000:3c:00.0   1-edge      nvme0q1
 26:          0       2100          0          0          0          0          0          0   PCI-MSIX-0000:3c:00.0   2-edge      nvme0q2
 27:       7300          0          0          0          0          0          0          0   PCI-MSIX-0000:3d:00.0   1-edge      ens5-rx-1
 28:          0       4150          0          0          0          0          0          0   PCI-MSIX-0000:3e:00.0   1-edge      mlx5_comp1
NMI:          0          0          0          0          0          0          0          0   Non-maskable interrupts
LOC:     100500     100500       5010       5010       5010       5010       5010       5010   Local timer interrupts
RES:        210        210         44         40         40         40         40         40   Rescheduling interrupts
CAL:        105        105         10         10         10         10         10         10   Function call interrupts
TLB:         52         52          5          5          5          8          5          5   TLB shootdowns
ERR:          0
MIS:          0
EOF
