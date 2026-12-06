#!/usr/bin/env bats
# ssh_config resolution and ProxyJump, proven with `ssh -G` and local-only connects.
# Requires an OpenSSH client >= 9.6 (the command-line hostname checks asserted below).

setup() {
  load ../lib/lab
  PROBE=$BATS_TEST_DIRNAME/sshcfg.sh
  T=$BATS_TEST_TMPDIR
  # Run under no SHELL of the host's choosing unless a test sets one.
  unset SHELL
}

# ssh_at_least MAJOR MINOR: the ssh client on PATH is OpenSSH MAJOR.MINOR or later (`ssh -V` prints "OpenSSH_10.0p2 ...").
ssh_at_least() {
  local v major minor
  v=$(ssh -V 2>&1)
  v=${v#OpenSSH_}
  major=${v%%.*}
  minor=${v#*.}
  minor=${minor%%[!0-9]*}
  [ "$major" -gt "$1" ] || { [ "$major" -eq "$1" ] && [ "$minor" -ge "$2" ]; }
}

# get CONFIG KEY HOST [SSH_ARG...]
get() {
  run_lab "$PROBE" get "$@"
}

# nlines FILE: output is the number of lines in FILE.
nlines() {
  # shellcheck disable=SC2016 # expansions belong to the shell under test
  run_lab_c 'wc -l <"$1" | tr -d " "' sh "$1"
}

# fileline FILE N: output is line N of FILE.
fileline() {
  # shellcheck disable=SC2016 # expansions belong to the shell under test
  run_lab_c 'sed -n "$2p" "$1"' sh "$1" "$2"
}

@test "the client is OpenSSH and reports its version" {
  run_lab_c 'ssh -V 2>&1'
  [ "$status" -eq 0 ]
  [[ $output == OpenSSH_* ]]
}

@test "first value wins: specific blocks before Host * decide, a negated pattern drops the whole block" {
  printf '%s\n' \
    'Host web1' '  User alice' \
    'Host web* !web9' '  User bob' '  Port 2200' \
    'Host *' '  User carol' '  Port 22' >"$T/c"
  get "$T/c" user web1
  [ "$output" = alice ]
  get "$T/c" port web1
  [ "$output" = 2200 ]
  get "$T/c" user web2
  [ "$output" = bob ]
  get "$T/c" user web9
  [ "$output" = carol ]
  get "$T/c" port web9
  [ "$output" = 22 ]
  get "$T/c" user other
  [ "$output" = carol ]
}

@test "first value wins: Host * placed first shadows every later block" {
  printf '%s\n' \
    'Host *' '  User carol' \
    'Host web*' '  User bob' >"$T/c"
  get "$T/c" user web2
  [ "$output" = carol ]
}

@test "Host patterns are case-sensitive but the printed hostname is lowercased" {
  printf '%s\n' 'Host web*' '  User bob' 'Host *' '  User fallback' >"$T/c"
  get "$T/c" user web2
  [ "$output" = bob ]
  get "$T/c" user WEB2
  [ "$output" = fallback ]
  get "$T/c" hostname WEB2
  [ "$output" = web2 ]
}

@test "Host matches the typed name; Match host matches the name after Hostname" {
  printf '%s\n' \
    'Host db' '  Hostname db01.internal' \
    'Host *.internal' '  User by-host-star' \
    'Match host *.internal' '  Port 2203' \
    'Host *' '  User fallback' >"$T/c"
  get "$T/c" user db
  [ "$output" = fallback ]
  get "$T/c" port db
  [ "$output" = 2203 ]
  get "$T/c" user db01.internal
  [ "$output" = by-host-star ]
}

@test "a second parse pass (Match final or canonicalization) lets Host patterns see the Hostname-substituted name" {
  printf '%s\n' 'Host db' '  Hostname db01.internal' 'Host *.internal' '  User by-host-star' 'Match final all' '  Port 1' >"$T/c"
  get "$T/c" user db
  [ "$output" = by-host-star ]
  get "$T/c" port db
  [ "$output" = 1 ]
}

@test "Match originalhost sees the typed alias, Match host the Hostname, and Match user the value set so far" {
  printf '%s\n' \
    'Host short' '  Hostname real.example.com' \
    'Match originalhost short' '  User by-original' \
    'Match host real.example.com' '  User by-host' '  Port 2201' \
    'Match host real.example.com user by-host' '  Port 2202' >"$T/c"
  get "$T/c" user short
  [ "$output" = by-original ]
  get "$T/c" port short
  [ "$output" = 2201 ]
}

@test "Match exec runs once per parse pass: a final pass doubles it, Match final exec runs only in that pass" {
  : >"$T/n1"
  printf '%s\n' "Match exec \"echo x >> $T/n1\"" '  User m' >"$T/c1"
  ssh -G -F "$T/c1" h >/dev/null 2>&1
  nlines "$T/n1"
  [ "$output" = 1 ]

  : >"$T/n2"
  printf '%s\n' "Match exec \"echo x >> $T/n2\"" '  User m' 'Match final all' '  Port 9' >"$T/c2"
  ssh -G -F "$T/c2" h >/dev/null 2>&1
  nlines "$T/n2"
  [ "$output" = 2 ]

  : >"$T/n3"
  printf '%s\n' "Match final exec \"echo f >> $T/n3\"" '  User m' >"$T/c3"
  ssh -G -F "$T/c3" h >/dev/null 2>&1
  nlines "$T/n3"
  [ "$output" = 1 ]
}

@test "Match exec is skipped when an earlier criterion on the line already failed" {
  : >"$T/n4"
  printf '%s\n' "Match host nomatch exec \"echo f >> $T/n4\"" '  User m' >"$T/c"
  ssh -G -F "$T/c" h >/dev/null 2>&1
  [ ! -s "$T/n4" ]
}

@test "Include: inside a non-matching Host block it is parse-only, and wildcards are read in lexical order" {
  mkdir "$T/inc"
  printf '%s\n' 'User from-include' 'Port 2222' >"$T/inc/a.conf"
  printf '%s\n' 'Port 3333' >"$T/inc/b.conf"
  printf '%s\n' "Host only-x" "  Include $T/inc/*.conf" 'Host *' '  User late' '  Port 1' >"$T/c"
  get "$T/c" user only-x
  [ "$output" = from-include ]
  get "$T/c" port only-x
  [ "$output" = 2222 ]
  get "$T/c" user other
  [ "$output" = late ]
  get "$T/c" port other
  [ "$output" = 1 ]
}

@test "Include does not override a value set earlier in the file" {
  mkdir "$T/inc"
  printf '%s\n' 'User from-include' 'Port 2222' >"$T/inc/a.conf"
  printf '%s\n' 'User first' "Include $T/inc/a.conf" >"$T/c"
  get "$T/c" user h
  [ "$output" = first ]
  get "$T/c" port h
  [ "$output" = 2222 ]
}

@test "Include that matches no file is silently skipped" {
  printf '%s\n' 'Include /nonexistent-dir/*.conf' 'User ok' >"$T/c"
  get "$T/c" user h
  [ "$output" = ok ]
}

# chain K: build f0..fK where each file includes the next and fK sets User deepK; top includes f0,
# so the file fK sits K + 1 levels of Include below the top file.
chain() {
  local k=$1 i=0
  mkdir -p "$T/chain"
  while [ "$i" -lt "$k" ]; do
    printf 'Include %s/chain/f%d\n' "$T" "$((i + 1))" >"$T/chain/f$i"
    i=$((i + 1))
  done
  printf 'User deep%d\n' "$k" >"$T/chain/f$k"
  printf 'Include %s/chain/f0\n' "$T" >"$T/top"
}

@test "Include nesting: 16 levels of Include work, the 17th aborts with 'Too many recursive configuration includes'" {
  chain 15
  get "$T/top" user h
  [ "$status" -eq 0 ]
  [ "$output" = deep15 ]
  chain 16
  run_lab "$PROBE" err "$T/top" h
  [ "$status" -eq 255 ]
  [ "$output" = "Too many recursive configuration includes" ]
}

@test "a file including itself aborts at the depth limit" {
  printf 'Include %s/self\n' "$T" >"$T/self"
  run_lab "$PROBE" err "$T/self" h
  [ "$status" -eq 255 ]
  [ "$output" = "Too many recursive configuration includes" ]
}

@test "an included file writable by group or others is refused, the -F file itself is not checked" {
  mkdir "$T/inc"
  printf '%s\n' 'Port 3333' >"$T/inc/w.conf"
  chmod 666 "$T/inc/w.conf"
  printf '%s\n' "Include $T/inc/w.conf" >"$T/c"
  run_lab "$PROBE" err "$T/c" h
  [ "$status" -eq 255 ]
  [ "$output" = "Bad owner or permissions on $T/inc/w.conf" ]
  chmod 644 "$T/inc/w.conf"
  chmod 666 "$T/c"
  get "$T/c" port h
  [ "$output" = 3333 ]
}

@test "syntax: keywords are case-insensitive, '=' separates, quotes group, comments end a line" {
  printf '%s\n' 'host=a' '  user=eq' 'HOST   "b c"  # a comment' '  User quoted' 'HoSt z' '  uSeR  mixed' >"$T/c"
  get "$T/c" user a
  [ "$output" = eq ]
  get "$T/c" user z
  [ "$output" = mixed ]
}

@test "an unknown directive aborts with status 255 unless IgnoreUnknown names it" {
  printf '%s\n' 'Host a' '  Frobnicate yes' >"$T/c"
  run_lab "$PROBE" err "$T/c" a
  [ "$status" -eq 255 ]
  [[ $output == *"line 2: Bad configuration option: frobnicate"* ]]
  printf '%s\n' 'IgnoreUnknown Frob*' 'Host a' '  Frobnicate yes' >"$T/c2"
  get "$T/c2" hostname a
  [ "$status" -eq 0 ]
  [ "$output" = a ]
}

@test "a bad directive aborts the run even inside a block that does not match" {
  printf '%s\n' 'Host zzz' '  Frobnicate yes' 'Host a' '  User u' >"$T/c"
  run_lab "$PROBE" err "$T/c" a
  [ "$status" -eq 255 ]
  [[ $output == *"line 2: Bad configuration option: frobnicate"* ]]
  [[ $output == *"terminating, 1 bad configuration options"* ]]
}

@test "Hostname expands %h" {
  printf '%s\n' 'Host app' '  Hostname %h.corp.example' >"$T/c"
  get "$T/c" hostname app
  [ "$output" = app.corp.example ]
}

@test "ProxyJump: the whole hop list is kept and printed by -G" {
  printf '%s\n' 'Host *.internal !gw.internal' '  ProxyJump ops@bastion.example.com:2222,gw.internal' >"$T/c"
  get "$T/c" proxyjump app.internal
  [ "$output" = "ops@bastion.example.com:2222,gw.internal" ]
  get "$T/c" proxyjump gw.internal
  [ "$output" = "<unset>" ]
}

@test "ProxyJump none disables an inherited jump, and -G then prints no proxyjump line" {
  printf '%s\n' 'Host bastion' '  ProxyJump none' 'Host *' '  ProxyJump bastion' >"$T/c"
  get "$T/c" proxyjump bastion
  [ "$output" = "<unset>" ]
  get "$T/c" proxyjump inner
  [ "$output" = bastion ]
}

@test "ProxyJump and ProxyCommand compete: whichever comes first wins" {
  printf '%s\n' 'Host x' '  ProxyCommand nc %h %p' '  ProxyJump j' >"$T/c1"
  printf '%s\n' 'Host x' '  ProxyJump j' '  ProxyCommand nc %h %p' >"$T/c2"
  get "$T/c1" proxycommand x
  [ "$output" = "nc %h %p" ]
  get "$T/c1" proxyjump x
  [ "$output" = "<unset>" ]
  get "$T/c2" proxyjump x
  [ "$output" = j ]
  get "$T/c2" proxycommand x
  [ "$output" = "<unset>" ]
}

@test "-J on the command line beats a ProxyCommand in the file, but not one given earlier with -o" {
  printf '%s\n' 'Host x' '  ProxyCommand nc %h %p' >"$T/c"
  get "$T/c" proxyjump x -J j2
  [ "$output" = j2 ]
  get "$T/c" proxycommand x -J j2
  [ "$output" = "<unset>" ]
  run_lab "$PROBE" err "$T/c" x -o 'ProxyCommand=nc %h %p' -J j2
  [ "$status" -eq 255 ]
  [ "$output" = "Cannot specify -J with ProxyCommand" ]
}

@test "-J syntax: one option only, hops comma-separated, IPv6 in brackets, shell metacharacters refused" {
  run_lab "$PROBE" err /dev/null h -J a -J b
  [ "$status" -eq 255 ]
  [[ $output == *"Only a single -J option is permitted"* ]]
  get /dev/null proxyjump tgt -J 'u@[::1]:2222,[fe80::1]'
  [ "$output" = 'u@[::1]:2222,[fe80::1]' ]
  run_lab "$PROBE" err /dev/null tgt -J 'a;b'
  # OpenSSH 10.3 added the check; before it the metacharacter is stored and handed to the jump host's ssh.
  # Distributions backport it: Debian's 10.0p1-7+deb13u3 refuses, Alpine's 10.0p2 accepts, so below 10.3
  # either outcome is allowed, but each must be the whole documented behavior.
  if ssh_at_least 10 3 || [ "$status" -ne 0 ]; then
    [ "$status" -eq 255 ]
    [[ $output == *'invalid hostname "a;b"'* ]]
    [[ $output == *"Invalid -J argument"* ]]
  else
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    get /dev/null proxyjump tgt -J 'a;b'
    [ "$output" = 'a;b' ]
  fi
}

@test "the jump list is stored last hop first: the nearest hop is run with -J for the earlier ones" {
  printf '%s\n' 'Host hop1 hop2' "  ProxyCommand sh -c 'exit 9'" \
    'Host target' '  Hostname target.invalid' '  Port 2022' '  ProxyJump alice@hop1:2200,hop2' >"$T/c"
  run_lab "$PROBE" implicit "$T/c" target
  [ "$status" -eq 0 ]
  expected=$(printf '%s\n' \
    "Setting implicit ProxyCommand from ProxyJump: ssh -J alice@hop1:2200 -F $T/c -v -W '[%h]:%p' hop2" \
    "Executing proxy command: exec ssh -J alice@hop1:2200 -F $T/c -v -W '[target.invalid]:2022' hop2" \
    "Setting implicit ProxyCommand from ProxyJump: ssh -l alice -p 2200 -F $T/c -v -W '[%h]:%p' hop1" \
    "Executing proxy command: exec ssh -l alice -p 2200 -F $T/c -v -W '[hop2]:22' hop1" \
    "Executing proxy command: exec sh -c 'exit 9'")
  [ "$output" = "$expected" ]
}

@test "a single jump host becomes ssh -l USER -p PORT -W '[%h]:%p' HOST, and the jump host gets its own stanza" {
  printf '%s\n' 'Host jump.invalid' "  ProxyCommand sh -c 'exit 9'" \
    'Host app' '  Hostname app.invalid' '  ProxyJump ops@jump.invalid:2200' >"$T/c"
  run_lab "$PROBE" implicit "$T/c" app
  expected=$(printf '%s\n' \
    "Setting implicit ProxyCommand from ProxyJump: ssh -l ops -p 2200 -F $T/c -v -W '[%h]:%p' jump.invalid" \
    "Executing proxy command: exec ssh -l ops -p 2200 -F $T/c -v -W '[app.invalid]:22' jump.invalid" \
    "Executing proxy command: exec sh -c 'exit 9'")
  [ "$output" = "$expected" ]
}

@test "a Host * ProxyJump that also matches the jump host is a loop; ProxyJump none ahead of it fixes it" {
  printf '%s\n' 'Host *' '  ProxyJump bastion' 'Host bastion' '  ProxyJump none' >"$T/bad"
  run_lab "$PROBE" run "$T/bad" bastion
  [ "$status" -eq 255 ]
  [[ $output == *"jumphost loop via bastion"* ]]
  printf '%s\n' 'Host bastion' '  ProxyJump none' "  ProxyCommand sh -c 'exit 9'" 'Host *' '  ProxyJump bastion' >"$T/good"
  get "$T/good" proxyjump bastion
  [ "$output" = "<unset>" ]
  run_lab "$PROBE" implicit "$T/good" inner
  [ "$status" -eq 0 ]
  [[ $output == *"-W '[inner]:22' bastion"* ]]
}

@test "ProxyCommand runs as exec under \$SHELL -c with %h %p %r %n expanded" {
  # shellcheck disable=SC2016 # the script text is written verbatim for the child shell
  printf '#!/bin/sh\nprintf "%%s\\n%%s\\n" "$1" "$2" >%s/shell.args\nexec /bin/sh "$@"\n' "$T" >"$T/recshell"
  chmod +x "$T/recshell"
  printf '%s\n' 'Host t' '  Hostname th.example' '  Port 2929' '  User tu' \
    "  ProxyCommand sh -c 'echo %h %p %r %n >> $T/pc.out; exit 7'" >"$T/c"
  : >"$T/pc.out"
  SHELL=$T/recshell run_lab "$PROBE" run "$T/c" t
  [ "$status" -eq 255 ]
  fileline "$T/pc.out" 1
  [ "$output" = "th.example 2929 tu t" ]
  fileline "$T/shell.args" 1
  [ "$output" = "-c" ]
  fileline "$T/shell.args" 2
  case $output in
    "exec sh -c "*) ;;
    *) false ;;
  esac
}

@test "a SHELL that cannot exec means the ProxyCommand never runs" {
  printf '%s\n' 'Host t' "  ProxyCommand sh -c 'echo ran >> $T/ran; exit 7'" >"$T/c"
  : >"$T/ran"
  SHELL=/bin/false run_lab "$PROBE" run "$T/c" t
  [ "$status" -eq 255 ]
  [ ! -s "$T/ran" ]
  run_lab "$PROBE" run "$T/c" t
  fileline "$T/ran" 1
  [ "$output" = ran ]
}

@test "%C is a 40-hex digest that changes when the jump list changes" {
  printf '%s\n' 'Host app' '  ProxyJump j1.example' >"$T/c"
  get "$T/c" controlpath app -o 'ControlPath=%C'
  a=$output
  get "$T/c" controlpath app -o 'ControlPath=%C' -J j2.example
  b=$output
  [[ $a =~ ^[0-9a-f]{40}$ ]]
  [[ $b =~ ^[0-9a-f]{40}$ ]]
  [ "$a" != "$b" ]
}

@test "hostnames from the command line are validated, hostnames from the file are not" {
  run_lab "$PROBE" err /dev/null 'a;b'
  [ "$status" -eq 255 ]
  [ "$output" = "hostname contains invalid characters" ]
  printf '%s\n' 'Host sem' '  Hostname a;b' >"$T/c"
  get "$T/c" hostname sem
  [ "$output" = "a;b" ]
}

@test "ssh:// URIs set user, host and port" {
  get /dev/null user ssh://bob@h.example:2022
  [ "$output" = bob ]
  get /dev/null port ssh://bob@h.example:2022
  [ "$output" = 2022 ]
}

@test "canonicalization is skipped for a proxied host but the config is still re-read for Match canonical" {
  printf '%s\n' 'Host svc' '  ProxyJump j.example' \
    'Match canonical host svc' '  User canon-pass' \
    'Host *' '  CanonicalizeHostname yes' '  CanonicalizeFallbackLocal no' '  CanonicalDomains corp.example' >"$T/c"
  get "$T/c" user svc
  [ "$status" -eq 0 ]
  [ "$output" = canon-pass ]
  get "$T/c" hostname svc
  [ "$output" = svc ]
}

@test "the probe behaves the same under every shell family" {
  printf '%s\n' 'Host a' '  User same' >"$T/c"
  get "$T/c" user a
  case $(lab_shell_family) in
    bash | zsh | zsh-sh | yash | busybox | posh | mksh | ksh93 | dash) [ "$output" = same ] ;;
    *) false ;;
  esac
}
