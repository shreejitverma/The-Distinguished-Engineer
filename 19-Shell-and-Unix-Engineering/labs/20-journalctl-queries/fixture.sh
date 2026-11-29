#!/bin/sh
# Emit a small journal in the Journal Export Format (https://systemd.io/JOURNAL_EXPORT_FORMATS/).
# Ten entries; entry 7 carries a binary-safe MESSAGE (name, newline, 8-byte little-endian
# length, data, newline) because its value contains a newline.
# The cursors and timestamps are fixed text, not real journal data.

entry() {
  # entry SEQ FIELD... : emit the address fields, then the given fields, then the blank separator
  seq=$1
  shift
  printf '__CURSOR=s=0;i=%s;b=1;m=%s;t=%s;x=0\n' "$seq" "$seq" "$seq"
  printf '__REALTIME_TIMESTAMP=%s\n' "$((1700000000000000 + seq * 1000000))"
  printf '__MONOTONIC_TIMESTAMP=%s\n' "$((seq * 1000000))"
  printf '_BOOT_ID=6c7c6013a26343b29e964691ff25d04c\n'
  for f in "$@"; do
    printf '%s\n' "$f"
  done
}

entry 1 _SYSTEMD_UNIT=nginx.service _UID=33 PRIORITY=6 'MESSAGE=GET /ok 200'
printf '\n'
entry 2 _SYSTEMD_UNIT=nginx.service _UID=33 PRIORITY=3 'MESSAGE=upstream timed out'
printf '\n'
entry 3 _SYSTEMD_UNIT=sshd.service _UID=0 PRIORITY=4 'MESSAGE=Failed password for root'
printf '\n'
entry 4 _PID=1 _UID=0 _SYSTEMD_CGROUP=/init.scope UNIT=nginx.service PRIORITY=6 'MESSAGE=Started nginx.service'
printf '\n'
entry 5 _UID=0 MESSAGE_ID=fc2e22bc6ee647b6b90729ab34a250b1 COREDUMP_UNIT=nginx.service PRIORITY=2 'MESSAGE=Process 100 (nginx) dumped core'
printf '\n'
entry 6 _UID=0 _SYSTEMD_UNIT=audit-helper.service OBJECT_SYSTEMD_UNIT=nginx.service PRIORITY=5 'MESSAGE=audit event about nginx'
printf '\n'
entry 7 _SYSTEMD_UNIT=cron.service _UID=0 PRIORITY=5
printf 'MESSAGE\n\007\000\000\000\000\000\000\000foo\nbar\n'
printf '\n'
entry 8 _SYSTEMD_UNIT=evil.service _UID=1000 UNIT=nginx.service PRIORITY=6 'MESSAGE=forged line claiming to be about nginx'
printf '\n'
entry 9 _SYSTEMD_UNIT=nginx-exporter.service _UID=65 PRIORITY=6 'MESSAGE=scrape ok'
printf '\n'
entry 10 _SYSTEMD_UNIT=session-3.scope _SYSTEMD_SLICE=user.slice _UID=1000 PRIORITY=6 'MESSAGE=login'
printf '\n'
