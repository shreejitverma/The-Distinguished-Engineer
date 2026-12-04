#!/usr/bin/env elvish
# demo.elv: the Elvish side of contrast.sh. Needs elvish 0.21.0 and LABIMPORTED in the environment.
# Run it through run-demo.sh; the matrix does not run it (no matrix image has elvish).

echo '== split'
var f = 'a b  c'
sh -c 'echo "argc=$#"' sh $f

echo '== glob'
try {
  put nomatch*
} catch e {
  echo 'exception='(to-string $e[reason])
}

echo '== pipestatus'
try {
  sh -c 'exit 3' | cat > /dev/null
} catch e {
  echo 'caught='$e[reason][type]' status='$e[reason][exit-status]
}
try {
  sh -c 'exit 3' | sh -c 'exit 4'
} catch e {
  echo 'caught='$e[reason][type]' count='(count $e[reason][exceptions])
}

echo '== subshell'
var x = 1
var out = [(set x = 2)]
echo 'cmdsub-x='$x
var before = $pwd
set out = [(cd /)]
if (eq $pwd $before) {
  echo 'cmdsub-cwd=kept'
} else {
  echo 'cmdsub-cwd=changed'
}
cd $before
{ set x = 3 } | nop
echo 'pipe-first-x='$x

echo '== env'
echo 'imported='$E:LABIMPORTED
try {
  eval 'echo $LABIMPORTED'
} catch e {
  echo 'bare-name='(to-string $e[reason])
}
set E:LABEXPORTED = first
set E:LABEXPORTED = second
var LABPLAIN = plain
sh -c 'printf "child-exported=%s child-plain=[%s]\n" "$LABEXPORTED" "$LABPLAIN"'

echo '== errexit'
fn f {
  false
  echo reached-in-if
}
if ?(f) { nop }
echo after-if
fn g {
  false
  echo reached-bare
}
g
echo not-reached
