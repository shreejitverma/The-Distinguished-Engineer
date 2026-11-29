#!/usr/bin/env bats
# Tests for the shell estate inventory: discovery, dialect classification, scoring, and the
# portability of the tool itself. Every run goes through run_lab so the matrix can swap the shell.
# shellcheck disable=SC2016 # single-quoted text is fixture content or code for the shell under test

setup() {
  load ../lib/lab
  LAB="$BATS_TEST_DIRNAME"
  INV="$LAB/inventory.sh"
  MK="$LAB/make-estate.sh"
  ESTATE="$BATS_TEST_TMPDIR/estate"
  META="$ESTATE.meta.tsv"
  export TMPDIR="$BATS_TEST_TMPDIR"
  lab_shell_words
  "${LAB_SHELL_WORDS[@]}" "$MK" "$ESTATE" >/dev/null
}

# has_line LINE: true when LINE is exactly one line of $output.
has_line() { printf '%s\n' "$output" | grep -Fxq -- "$1"; }

# rows: print "score<TAB>tier<TAB>path" for every table row of $output.
rows() {
  printf '%s\n' "$output" | awk -F'\t' '/^#/ || $1 == "rank" { next } { print $2 "\t" $3 "\t" $NF }'
}

# cols N: print the 1-based column N followed by the path for every table row of $output.
cols() {
  printf '%s\n' "$output" | awk -F'\t' -v n="$1" '/^#/ || $1 == "rank" { next } { print $n "\t" $NF }'
}

@test "usage errors exit 2: no arguments, a bad -n, a missing directory, an unreadable META" {
  run_lab "$INV"
  [ "$status" -eq 2 ]
  [[ "$output" == *"usage: inventory.sh"* ]]
  run_lab "$INV" -n abc "$ESTATE"
  [ "$status" -eq 2 ]
  run_lab "$INV" "$ESTATE/does-not-exist"
  [ "$status" -eq 2 ]
  [[ "$output" == *"not a directory"* ]]
  run_lab "$INV" "$ESTATE" "$BATS_TEST_TMPDIR/no-such-meta"
  [ "$status" -eq 2 ]
  [[ "$output" == *"cannot read META"* ]]
}

@test "the ranking, tiers and scores of the sample estate are exact" {
  run_lab "$INV" "$ESTATE"
  [ "$status" -eq 0 ]
  want=$(printf '%s\t%s\t%s\n' \
    16 critical .github/workflows/ci.yml \
    12 high ci/build.sh \
    8 medium bin/backup.sh \
    6 medium Dockerfile \
    4 medium Makefile \
    2 low lib/helpers.sh \
    2 low win/deploy.sh \
    1 low "bin/my script.sh" \
    1 low legacy/old.ksh \
    1 low misc/a.sh \
    1 low misc/b \
    1 low misc/c \
    1 low misc/d \
    1 low tools/clean)
  got=$(rows)
  [ "$got" = "$want" ]
}

@test "the summary counts every script, interpreter, dialect, tier and flag" {
  run_lab "$INV" "$ESTATE"
  [ "$status" -eq 0 ]
  has_line '# scripts: 14'
  has_line '# non-shell interpreters: python3=1'
  has_line '# unreadable (not scanned): 0'
  has_line '# by dialect: bash=5 busybox=1 dash=1 ksh=1 mksh=1 sh=3 sh?=1 zsh=1'
  has_line '# by tier: critical=1 high=1 medium=3 low=9'
  has_line '# by flag: ci-injection=1 crlf=1 mismatch=1 net=3 no-errexit=8 no-shebang=1 pipe-to-sh=2 rm-rf-var=3 sudo=1'
  has_line '# exposure: no META given, so owner, user and runs_per_day are not scored'
}

@test "the flags column names exactly the features each file has" {
  run_lab "$INV" "$ESTATE"
  [ "$status" -eq 0 ]
  want=$(printf '%s\t%s\n' \
    pipe-to-sh,net,ci-injection .github/workflows/ci.yml \
    mismatch,pipe-to-sh,net,no-errexit ci/build.sh \
    rm-rf-var,sudo bin/backup.sh \
    rm-rf-var,net Dockerfile \
    rm-rf-var Makefile \
    no-shebang lib/helpers.sh \
    crlf,no-errexit win/deploy.sh \
    no-errexit "bin/my script.sh" \
    no-errexit legacy/old.ksh \
    no-errexit misc/a.sh \
    no-errexit misc/b \
    no-errexit misc/c \
    no-errexit misc/d \
    - tools/clean)
  got=$(cols 10)
  [ "$got" = "$want" ]
}

@test "dialect and how it was determined come from the shebang, the extension or the surface" {
  run_lab "$INV" "$ESTATE"
  [ "$status" -eq 0 ]
  want=$(printf '%s %s\t%s\n' \
    bash surface .github/workflows/ci.yml \
    sh shebang ci/build.sh \
    bash shebang bin/backup.sh \
    sh surface Dockerfile \
    sh surface Makefile \
    'sh?' ext lib/helpers.sh \
    bash shebang win/deploy.sh \
    dash shebang "bin/my script.sh" \
    ksh shebang legacy/old.ksh \
    bash shebang misc/a.sh \
    busybox shebang misc/b \
    zsh shebang misc/c \
    mksh shebang misc/d \
    bash shebang tools/clean)
  got=$(printf '%s\n' "$output" | awk -F'\t' '/^#/ || $1 == "rank" { next } { print $7 " " $8 "\t" $NF }')
  [ "$got" = "$want" ]
}

@test "the scan prunes .git and does not follow symlinks, but does scan the same file elsewhere" {
  run_lab "$INV" "$ESTATE"
  [ "$status" -eq 0 ]
  [[ "$output" != *".git/hooks"* ]]
  [[ "$output" != *"link.sh"* ]]
  has_line '# scripts: 14'
  cp "$ESTATE/.git/hooks/pre-commit" "$ESTATE/hooks-copy"
  run_lab "$INV" "$ESTATE"
  [ "$status" -eq 0 ]
  has_line '# scripts: 15'
  [[ "$output" == *$'\thooks-copy' ]] || [[ "$output" == *$'\thooks-copy\n'* ]]
}

@test "every table row has 11 columns even when the name has spaces, tabs or newlines" {
  tab=$(printf '\t')
  nl='
'
  printf '#!/bin/sh\ntrue\n' >"$ESTATE/odd${tab}tab.sh"
  printf '#!/bin/sh\ntrue\n' >"$ESTATE/odd${nl}newline.sh"
  run_lab "$INV" "$ESTATE"
  [ "$status" -eq 0 ]
  has_line '# scripts: 16'
  bad=$(printf '%s\n' "$output" | awk -F'\t' '/^#/ || $1 == "rank" { next } NF != 11 { n++ } END { print n + 0 }')
  [ "$bad" = 0 ]
  want_tab=$(printf '\todd?tab.sh')
  want_nl=$(printf '\todd?newline.sh')
  [[ "$output" == *"$want_tab"* ]]
  [[ "$output" == *"$want_nl"* ]]
  [[ "$output" == *$'\tbin/my script.sh'* ]]
}

@test "runtime evidence reorders the ranking: a root cron job outranks a noisy owned script" {
  run_lab "$INV" "$ESTATE"
  [ "$status" -eq 0 ]
  without=$(rows)
  run_lab "$INV" "$ESTATE" "$META"
  [ "$status" -eq 0 ]
  has_line '# by tier: critical=1 high=3 medium=1 low=9'
  [[ "$output" != *"no META given"* ]]
  want=$(printf '%s\t%s\t%s\n' \
    20 critical .github/workflows/ci.yml \
    15 high bin/backup.sh \
    12 high ci/build.sh \
    9 high Dockerfile \
    6 medium Makefile \
    3 low lib/helpers.sh \
    3 low win/deploy.sh \
    2 low "bin/my script.sh" \
    2 low legacy/old.ksh \
    2 low misc/a.sh \
    2 low misc/b \
    2 low misc/c \
    2 low misc/d \
    1 low tools/clean)
  got=$(rows)
  [ "$got" = "$want" ]
  [ "$without" != "$got" ]
  # backup.sh was below ci/build.sh without evidence (8 < 12) and is above it with evidence (15 > 12)
  first=$(printf '%s\n' "$got" | awk -F'\t' '$3 == "bin/backup.sh" || $3 == "ci/build.sh" { print $3; exit }')
  [ "$first" = bin/backup.sh ]
  first=$(printf '%s\n' "$without" | awk -F'\t' '$3 == "bin/backup.sh" || $3 == "ci/build.sh" { print $3; exit }')
  [ "$first" = ci/build.sh ]
  flags=$(cols 10)
  [[ "$flags" == *$'rm-rf-var,sudo,ownerless,root,frequent\tbin/backup.sh'* ]]
}

@test "-n limits the rows but not the summary, and says so" {
  run_lab "$INV" -n 3 "$ESTATE"
  [ "$status" -eq 0 ]
  has_line '# scripts: 14'
  has_line '# showing top 3 of 14; rerun without -n for all'
  got=$(rows)
  mapfile -t lines <<<"$got"
  [ "${#lines[@]}" -eq 3 ]
  run_lab "$INV" -n 14 "$ESTATE"
  [ "$status" -eq 0 ]
  [[ "$output" != *"showing top"* ]]
  run_lab "$INV" -n 0 "$ESTATE"
  [ "$status" -eq 0 ]
  [[ "$output" != *"showing top"* ]]
}

@test "an estate with no scripts reports zero and prints no table" {
  mkdir "$BATS_TEST_TMPDIR/empty"
  printf 'just text\n' >"$BATS_TEST_TMPDIR/empty/README"
  : >"$BATS_TEST_TMPDIR/empty/zero-length.sh"
  run_lab "$INV" "$BATS_TEST_TMPDIR/empty"
  [ "$status" -eq 0 ]
  has_line '# scripts: 0'
  has_line '# non-shell interpreters: none'
  has_line '# by dialect: none'
  [[ "$output" != *$'rank\t'* ]]
}

@test "an unreadable file is counted, and does not stop the rest of the batch" {
  # find's order inside one batch is not fixed, so add 40 readable non-executable scripts next to
  # the unreadable one: a scan that aborted at it would lose every file listed after it, and the
  # chance that none follows it is 1 in 41 on a filesystem that orders names by hash.
  printf '#!/bin/sh\ntrue\n' >"$ESTATE/hidden.sh"
  n=0
  while [ "$n" -lt 40 ]; do
    printf '#!/bin/sh\ntrue\n' >"$ESTATE/late$n.sh"
    chmod 644 "$ESTATE/late$n.sh"
    n=$((n + 1))
  done
  chmod 000 "$ESTATE/hidden.sh"
  run_lab "$INV" "$ESTATE"
  readable=0
  if [ -r "$ESTATE/hidden.sh" ]; then
    readable=1
  fi
  chmod 600 "$ESTATE/hidden.sh"
  [ "$status" -eq 0 ]
  if [ "$readable" = 1 ]; then
    has_line '# unreadable (not scanned): 0'
    has_line '# scripts: 55'
  else
    has_line '# unreadable (not scanned): 1'
    has_line '# scripts: 54'
  fi
}

@test "feature detectors fire on the evidence and stay quiet on the controls" {
  d="$BATS_TEST_TMPDIR/feat"
  mkdir "$d"
  printf '#!/bin/bash\nset -e\neval "$cmd"\n' >"$d/eval.sh"
  printf '#!/bin/bash\nset -e\ndd if=/dev/zero of="$1" bs=1M\n' >"$d/destr.sh"
  printf '#!/bin/bash\nset -e\nAPI_TOKEN=example-NOT-A-REAL-TOKEN\n' >"$d/secret.sh"
  printf '#!/bin/bash\nset -e\nAPI_TOKEN="$API_TOKEN"\nTOKEN_FILE=${HOME}/t\n' >"$d/nosecret.sh"
  printf '#!/bin/bash\nset -e\n# rm -rf "$X"/*\n# sudo reboot\ntrue\n' >"$d/commented.sh"
  printf '#!/bin/bash\nset -e\nrm -rf /var/cache/build/*\n' >"$d/rmsafe.sh"
  printf '#!/bin/bash\nset -e\nrm -r -f "$X"\n' >"$d/rmsep.sh"
  printf 'x=${v//a/b}\nsource ./f\narr=(1 2)\n' >"$d/bashisms.sh"
  printf '#!/bin/sh\nset -e\n[ "$a" == "$b" ] && true\n' >"$d/bracket.sh"
  printf '#!/bin/sh\nset -eu\nif [ "$a" = b ]; then echo "x"; fi\nv=${v:-d}\n' >"$d/posixok.sh"
  printf '#!/bin/bash\nset -e\nsudo rsync -a /a host:/b\n' >"$d/sudo-net.sh"
  printf '#!/bin/bash\nset -e\nwget -qO- https://example.invalid/x | sudo bash\n' >"$d/pipe.sh"
  printf '#!/bin/sh\nset -o errexit\ntrue\n' >"$d/strict-long.sh"
  run_lab "$INV" "$d"
  [ "$status" -eq 0 ]
  want=$(printf '%s\t%s\n' \
    no-shebang,bashisms bashisms.sh \
    mismatch bracket.sh \
    - commented.sh \
    destructive destr.sh \
    eval eval.sh \
    - nosecret.sh \
    pipe-to-sh,sudo,net pipe.sh \
    - posixok.sh \
    - rmsafe.sh \
    - rmsep.sh \
    secret secret.sh \
    - strict-long.sh \
    sudo,net sudo-net.sh)
  tab=$(printf '\t')
  cols 10 >"$BATS_TEST_TMPDIR/cols.txt"
  got=$(LC_ALL=C sort -t "$tab" -k2,2 "$BATS_TEST_TMPDIR/cols.txt")
  [ "$got" = "$want" ]
  pipe=$(printf '%s\n' "$output" | awk -F'\t' '$NF == "pipe.sh" { print $2 " " $3 " " $4 "x" $5 }')
  [ "$pipe" = "10 high 2x5" ]
  pipe=$(printf '%s\n' "$output" | awk -F'\t' '$NF == "sudo-net.sh" { print $2 " " $3 " " $4 "x" $5 }')
  [ "$pipe" = "4 medium 1x4" ]
}

@test "a CRLF shebang names an interpreter that does not exist, so the script never runs" {
  d="$BATS_TEST_TMPDIR/crlf"
  mkdir "$d"
  printf '#!/bin/sh\r\n: > "$1"\r\n' >"$d/bad"
  printf '#!/bin/sh\n: > "$1"\n' >"$d/good"
  chmod +x "$d/bad" "$d/good"
  run_lab_c '"$0" "$1"' "$d/good" "$d/good.marker"
  [ "$status" -eq 0 ]
  [ -e "$d/good.marker" ]
  run_lab_c '"$0" "$1"' "$d/bad" "$d/bad.marker"
  [ "$status" -ne 0 ]
  [ ! -e "$d/bad.marker" ]
  run_lab "$INV" "$d"
  [ "$status" -eq 0 ]
  got=$(cols 10)
  [[ "$got" == *$'crlf,no-errexit\tbad'* ]]
  [[ "$got" == *$'no-errexit\tgood'* ]]
  [[ "$got" != *$'crlf,no-errexit\tgood'* ]]
}

@test "a file with no shebang runs under the caller, a shebang file under the shell it names" {
  d="$BATS_TEST_TMPDIR/dialect"
  mkdir "$d"
  printf 'echo "${BASH_VERSION:+bash}"\n' >"$d/nobang"
  printf '#!/bin/sh\necho "${BASH_VERSION:+bash}"\n' >"$d/withbang"
  chmod +x "$d/nobang" "$d/withbang"
  self=$("${LAB_SHELL_WORDS[@]}" -c 'echo "${BASH_VERSION:+bash}"')
  sh_out=$(/bin/sh -c 'echo "${BASH_VERSION:+bash}"')
  run_lab_c '"$0"' "$d/withbang"
  [ "$status" -eq 0 ]
  [ "$output" = "$sh_out" ]
  run_lab_c '"$0"' "$d/nobang"
  [ "$status" -eq 0 ]
  nobang_out=$output
  case $(lab_shell_family) in
    bash) [ "$nobang_out" = bash ] ;;
    dash) [ "$nobang_out" = "$sh_out" ] ;;
    zsh | zsh-sh | yash | busybox | posh | mksh | ksh93) [ "$nobang_out" = "$self" ] || [ "$nobang_out" = "$sh_out" ] ;;
    *) false ;;
  esac
  run_lab "$INV" "$d"
  [ "$status" -eq 0 ]
  got=$(cols 8)
  [[ "$got" == *$'shebang\twithbang'* ]]
  [[ "$got" != *nobang* ]]
}

@test "the same #!/bin/sh file is a different language on different shells, and the inventory flags it" {
  d="$BATS_TEST_TMPDIR/dq"
  mkdir "$d"
  cat >"$d/dq.sh" <<'EOT'
#!/bin/sh
printf '%s\n' $'x'
EOT
  run_lab "$d/dq.sh"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    dash | posh) [ "$output" = '$x' ] ;;
    bash | zsh | zsh-sh | yash | busybox | mksh | ksh93) [ "$output" = x ] ;;
    *) false ;;
  esac
  run_lab "$INV" "$d"
  [ "$status" -eq 0 ]
  got=$(cols 10)
  want=$(printf 'mismatch,no-errexit\tdq.sh')
  [ "$got" = "$want" ]
}

@test "every awk implementation on this machine produces a byte-identical report" {
  run_lab "$INV" "$ESTATE" "$META"
  [ "$status" -eq 0 ]
  baseline=$output
  awks=$(lab_awks)
  count=0
  while IFS= read -r cmd; do
    case $cmd in
      "busybox awk")
        a="$BATS_TEST_TMPDIR/bbawk"
        printf '#!/bin/sh\nexec busybox awk "$@"\n' >"$a"
        chmod +x "$a"
        ;;
      *) a=$cmd ;;
    esac
    AWK=$a run_lab "$INV" "$ESTATE" "$META"
    [ "$status" -eq 0 ]
    [ "$output" = "$baseline" ]
    count=$((count + 1))
  done <<<"$awks"
  [ "$count" -ge 1 ]
}

@test "the scratch directory is created under TMPDIR during the run and removed after it" {
  shim="$BATS_TEST_TMPDIR/shim"
  mkdir "$shim"
  REAL_SORT=$(command -v sort)
  SEEN="$BATS_TEST_TMPDIR/seen"
  export REAL_SORT SEEN
  cat >"$shim/sort" <<'EOT'
#!/bin/sh
for d in "$TMPDIR"/inventory.*; do
  if [ -d "$d" ]; then
    printf '%s\n' "$d" >>"$SEEN"
  fi
done
exec "$REAL_SORT" "$@"
EOT
  chmod +x "$shim/sort"
  PATH="$shim:$PATH" run_lab "$INV" "$ESTATE"
  [ "$status" -eq 0 ]
  [ -s "$SEEN" ]
  leftovers=$(find "$BATS_TEST_TMPDIR" -maxdepth 1 -name 'inventory.*')
  [ -z "$leftovers" ]
}
