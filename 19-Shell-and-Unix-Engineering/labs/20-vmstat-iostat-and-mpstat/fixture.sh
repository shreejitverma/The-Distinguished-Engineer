#!/bin/sh
# fixture.sh: write two hand-made snapshots of the Linux counter files, 10 seconds apart.
# Usage: fixture.sh DIR   (creates DIR/prev, DIR/curr, DIR/reset and DIR/old; DIR must not exist)
#
# Every number is chosen so the answer can be checked by hand:
#   2 CPUs, USER_HZ = 100, so 10 seconds is 1000 jiffies per CPU and 2000 for both.
#   cpu0 spends 400 jiffies in user (100 of them as guest), cpu1 spends 100 user, 50 nice, 100 steal.
#   sda: 200 reads and 400 writes complete, the device has at least one request in flight for 4000 ms.
#   nvme0n1: 100000 reads of 4 KiB complete, 8 in flight on average, always busy.
set -eu

[ "$#" -eq 1 ] || {
  printf 'usage: fixture.sh DIR\n' >&2
  exit 64
}
dir=$1
mkdir "$dir"
mkdir "$dir/prev" "$dir/curr" "$dir/reset" "$dir/old"

cat >"$dir/prev/stat" <<'STAT'
cpu  5000 500 1500 11000 500 100 400 0 0 0
cpu0 4000 0 1000 4000 500 100 400 0 0 0
cpu1 1000 500 500 7000 0 0 0 0 0 0
intr 5000000 100 200
ctxt 10000000
btime 1700000000
processes 4000
procs_running 3
procs_blocked 0
softirq 100 10 20
STAT
cat >"$dir/curr/stat" <<'STAT'
cpu  5500 550 1650 12100 550 110 440 100 100 0
cpu0 4400 0 1100 4400 550 110 440 0 100 0
cpu1 1100 550 550 7700 0 0 0 100 0 0
intr 5004500 100 200
ctxt 10012345
btime 1700000000
processes 4100
procs_running 5
procs_blocked 2
softirq 150 15 30
STAT

printf '5000.00 9000.00\n' >"$dir/prev/uptime"
printf '5010.00 9020.00\n' >"$dir/curr/uptime"

printf 'pgpgin 1000\npgpgout 5000\npswpin 10\npswpout 0\n' >"$dir/prev/vmstat"
printf 'pgpgin 1025\npgpgout 5304\npswpin 30\npswpout 3\n' >"$dir/curr/vmstat"

cat >"$dir/prev/meminfo" <<'MEM'
MemTotal:       16000000 kB
MemFree:         2100000 kB
Buffers:           90000 kB
Cached:          4900000 kB
SReclaimable:     390000 kB
SwapTotal:       2000000 kB
SwapFree:        1500000 kB
MEM
cat >"$dir/curr/meminfo" <<'MEM'
MemTotal:       16000000 kB
MemFree:         2000000 kB
Buffers:          100000 kB
Cached:          5000000 kB
SReclaimable:     400000 kB
SwapTotal:       2000000 kB
SwapFree:        1500000 kB
MEM

# major minor name rio rmerge rsect ruse wio wmerge wsect wuse running use aveq dio dmerge dsect duse fio fuse
cat >"$dir/prev/diskstats" <<'DISK'
   8       0 sda 1000 100 80000 5000 2000 400 160000 20000 0 6000 25000 0 0 0 0 0 0
   8       1 sda1 500 50 40000 2500 1000 200 80000 10000 0 3000 12500 0 0 0 0 0 0
 259       0 nvme0n1 100000 0 800000 40000 50000 0 400000 30000 0 20000 70000 0 0 0 0 0 0
DISK
cat >"$dir/curr/diskstats" <<'DISK'
   8       0 sda 1200 150 96000 6000 2400 500 168000 28000 3 10000 34000 0 0 0 0 0 0
   8       1 sda1 600 60 48000 3000 1200 240 84000 11000 0 3500 14000 0 0 0 0 0 0
 259       0 nvme0n1 200000 0 1600000 120000 50000 0 400000 30000 8 30000 150000 0 0 0 0 0 0
DISK

# reset: the same device after a re-attach, so every counter is lower than in prev
cp "$dir/curr/stat" "$dir/curr/uptime" "$dir/curr/vmstat" "$dir/curr/meminfo" "$dir/reset/"
cat >"$dir/reset/diskstats" <<'DISK'
   8       0 sda 10 0 80 5 20 0 160 20 0 6 25 0 0 0 0 0 0
 259       0 nvme0n1 10 0 80 4 5 0 40 3 0 2 7 0 0 0 0 0 0
DISK

# old: a kernel that prints only the first 11 statistics (no discard or flush fields)
cp "$dir/curr/stat" "$dir/curr/uptime" "$dir/curr/vmstat" "$dir/curr/meminfo" "$dir/old/"
cat >"$dir/old/diskstats" <<'DISK'
   8       0 sda 1200 150 96000 6000 2400 500 168000 28000 3 10000 34000
   8       1 sda1 600 60 48000 3000 1200 240 84000 11000 0 3500 14000
 259       0 nvme0n1 200000 0 1600000 120000 50000 0 400000 30000 8 30000 150000
DISK
