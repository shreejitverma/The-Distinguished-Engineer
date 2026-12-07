#!/bin/sh
# Walk one shell through the decisions execute_cmd.c makes for a simple command.
# Usage: walk.sh DIR   (DIR is an existing, writable scratch directory)
# Every line is computed by the shell under test; nothing is a constant answer.

dir=$1
mkdir "$dir/bin"
PATH=$dir/bin:$PATH

printf '#!/bin/sh\nprintf PATH\n' >"$dir/bin/probe_cmd"
printf 'data\n' >"$dir/data"
printf '#!/nonexistent/interp\n' >"$dir/badinterp"
chmod 755 "$dir/bin/probe_cmd" "$dir/badinterp"
chmod 644 "$dir/data"

# yesno A B: print yes when the two strings are equal, else no.
yesno() {
  if [ "$1" = "$2" ]; then
    echo yes
  else
    echo no
  fi
}

# Step 1: the name is looked up as a function before the PATH search.
probe_cmd() { printf FUNC; }
r=$(probe_cmd)
printf 'order function-over-path: %s\n' "$r"
r=$(command probe_cmd)
printf 'order command-bypass: %s\n' "$r"
unset -f probe_cmd
r=$(probe_cmd)
printf 'order path-after-unset: %s\n' "$r"

# Step 2: the status ladder of POSIX XCU 2.8.2.
{ nosuchcmd_zzz; } 2>/dev/null
printf 'status not-found: %s\n' "$?"
{ "$dir/data"; } 2>/dev/null
printf 'status not-executable: %s\n' "$?"
{ "$dir"; } 2>/dev/null
printf 'status directory: %s\n' "$?"
{ "$dir/badinterp"; } 2>/dev/null
printf 'status bad-interpreter: %s\n' "$?"
# shellcheck disable=SC2091 # a command name that is only a substitution is the subject
$(exit 5)
printf 'status comsub-only: %s\n' "$?"
# shellcheck disable=SC2091 # same, with a redirection that succeeds
$(exit 6) >/dev/null
printf 'status comsub-with-redirect: %s\n' "$?"

# Step 3: pipelines.
false | true
first=$?
true | false
second=$?
printf 'pipeline status: %s %s\n' "$first" "$second"
# shellcheck disable=SC3040 # pipefail support is detected at run time, not assumed
if (set -o pipefail) 2>/dev/null; then
  r=$(
    # shellcheck disable=SC3040 # same
    set -o pipefail
    false | true
    echo "$?"
  )
else
  r=unsupported
fi
printf 'pipeline pipefail: %s\n' "$r"
unset v
# shellcheck disable=SC2030,SC2031 # whether the assignment survives the pipeline is the subject
echo x | read -r v
# shellcheck disable=SC2031 # reading v after the pipeline is the subject
r=$(yesno "${v-}" x)
printf 'pipeline last-in-current-shell: %s\n' "$r"

# Step 4: assignments that precede a command name.
unset X
X=1 :
r=$(yesno "${X-}" 1)
printf 'assignment special-builtin-persists: %s\n' "$r"
unset X
show_x() { printf 'assignment function-sees: %s\n' "${X-unset}"; }
X=1 show_x
r=$(yesno "${X-}" 1)
printf 'assignment function-persists: %s\n' "$r"
unset X

# Step 5: redirection errors, observed from inside a subshell so the probe itself survives.
out=$(
  { : >"$dir/no/such/dir/x"; } 2>/dev/null
  echo after
)
r=$(yesno "$out" after)
printf 'redirect special-builtin-error-continues: %s\n' "$r"
out=$(
  { echo hi >"$dir/no/such/dir/x"; } 2>/dev/null
  echo after
)
r=$(yesno "$out" after)
printf 'redirect regular-builtin-error-continues: %s\n' "$r"

# Step 6: errexit is switched off in tested contexts, even inside a function.
body() {
  false
  printf reached
}
out=$(
  set -e
  # shellcheck disable=SC2310 # the test observes how this context suppresses errexit in body
  if body; then :; fi
)
printf 'errexit if-context: [%s]\n' "$out"
out=$(
  set -e
  # shellcheck disable=SC2310 # the test observes how this context suppresses errexit in body
  body || true
)
printf 'errexit or-context: [%s]\n' "$out"
out=$(
  set -e
  body
  printf notreached
)
printf 'errexit plain-context: [%s]\n' "$out"

# Step 7: loops. "$@" is expanded once, before the first iteration.
acc=
set -- a b c
for i in "$@"; do
  set -- x
  acc=$acc$i
done
printf 'loop for-expands-once: %s\n' "$acc"
while false; do :; done
printf 'loop never-ran-status: %s\n' "$?"
# shellcheck disable=SC2043 # one iteration is enough to observe the body status
for i in 1; do
  (exit 3)
done
printf 'loop body-status: %s\n' "$?"
