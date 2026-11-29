#!/bin/sh
# redirection-ledger: show how redirection order, noclobber, <> and quoting behave.
# Usage: redirection-ledger.sh DIR   (DIR is an empty scratch directory the script fills)
# Prints one "label: value" line per probe.
cd "$1" || exit 2

both() {
  echo out
  echo err >&2
}

# join FILE: print the file with newlines turned into commas, so a result fits on one line.
join() {
  tr '\n' , <"$1"
}

# 1. Redirections run left to right: ">file 2>&1" sends both streams to the file.
both >first 2>&1
got=$(join first)
printf 'file-first: %s\n' "$got"

# 2. "2>&1 >file" duplicates the OLD stdout (the command substitution pipe) onto fd 2 first.
cap=$(both 2>&1 >second)
got=$(join second)
printf 'dup-first: captured=%s file=%s\n' "$cap" "$got"

# 3. noclobber: ">" refuses an existing regular file, ">|" overrides, /dev/null is not regular.
set -C
: >guard
if (echo x >guard) 2>/dev/null; then refused=no; else refused=yes; fi
echo y >|guard
if echo z >/dev/null; then devnull=ok; else devnull=refused; fi
set +C
got=$(cat guard)
printf 'noclobber: refused=%s override=%s devnull=%s\n' "$refused" "$got" "$devnull"

# 4. "<>" opens read-write without truncating: the write lands at offset 0.
printf abcdef >rw
{ printf Z >&3; } 3<>rw
got=$(cat rw)
printf 'readwrite: %s\n' "$got"

# 5. A quoted digit is not a file descriptor, and a quoted operator is not an operator.
# The eval strings keep the two tokens adjacent, which a formatter would otherwise change.
eval 'echo \2>quoted-digit'
got=$(cat quoted-digit)
printf 'quoted-digit: file=%s\n' "$got"
qo=$(eval 'echo 2\>quoted-operator')
if [ -e quoted-operator ]; then created=yes; else created=no; fi
printf 'quoted-operator: out=%s created=%s\n' "$qo" "$created"

# 6. Closing a descriptor makes later writes to it fail.
exec 3>closed
exec 3>&-
if (echo x 2>/dev/null >&3) 2>/dev/null; then closed=wrote; else closed=failed; fi
printf 'closed-fd: %s\n' "$closed"

# 7. Here-documents: an unquoted delimiter expands, a quoted one does not.
x=ab
cat >hd-unquoted <<EOT
$x $((2 * 3)) \$x
EOT
cat >hd-quoted <<'EOT'
$x $((2 * 3)) \$x
EOT
got=$(cat hd-unquoted)
printf 'heredoc-unquoted: %s\n' "$got"
got=$(cat hd-quoted)
printf 'heredoc-quoted: %s\n' "$got"
