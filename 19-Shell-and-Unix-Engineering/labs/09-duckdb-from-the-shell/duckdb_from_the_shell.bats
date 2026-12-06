#!/usr/bin/env bats
# duckdb_from_the_shell.bats: the duckdb CLI as a Unix filter - agent-mode rendering, default
# output on a pipe, per-input-path error handling, CSV and JSON output fidelity, type sniffing,
# NDJSON recovery, value passing, safe mode, file locks, SIGPIPE, globs, and stdin/stdout paths.
# The shell under test builds argv, environment, and pipelines for duckdb; the behavior asserted
# here belongs to the duckdb binary on PATH (or named by $DUCKDB, v2.0 or later), except the
# SIGPIPE status encoding and whether a shell pipeline's /dev/stdin and /dev/stdout can be
# reopened by path (ksh93u+m on Linux uses socketpair(2), which Linux open(2) refuses).
# shellcheck disable=SC2016 # every run_lab_c string is expanded by the shell under test

setup_file() {
  cat >"$BATS_FILE_TMPDIR/anonpipe.c" <<'EOF'
#include <errno.h>
#include <signal.h>
#include <string.h>
#include <sys/wait.h>
#include <unistd.h>

int main(int argc, char **argv) {
  int sep = -1, pfd[2], st_l = 0, st_r = 0, i;
  pid_t pl, pr;
  for (i = 1; i < argc; i++) {
    if (strcmp(argv[i], "--") == 0) {
      sep = i;
      break;
    }
  }
  if (sep <= 1 || sep >= argc - 1 || pipe(pfd) < 0)
    return 2;
  argv[sep] = NULL;
  pl = fork();
  if (pl < 0)
    return 2;
  if (pl == 0) {
    signal(SIGPIPE, SIG_DFL);
    close(pfd[0]);
    if (dup2(pfd[1], STDOUT_FILENO) < 0)
      _exit(126);
    close(pfd[1]);
    execvp(argv[1], argv + 1);
    _exit(127);
  }
  pr = fork();
  if (pr < 0) {
    close(pfd[0]);
    close(pfd[1]);
    kill(pl, SIGKILL);
    waitpid(pl, NULL, 0);
    return 2;
  }
  if (pr == 0) {
    close(pfd[1]);
    if (dup2(pfd[0], STDIN_FILENO) < 0)
      _exit(126);
    close(pfd[0]);
    execvp(argv[sep + 1], argv + sep + 1);
    _exit(127);
  }
  close(pfd[0]);
  close(pfd[1]);
  while (waitpid(pr, &st_r, 0) < 0 && errno == EINTR) {
  }
  while (waitpid(pl, &st_l, 0) < 0 && errno == EINTR) {
  }
  if (WIFEXITED(st_r))
    return WEXITSTATUS(st_r);
  if (WIFSIGNALED(st_r))
    return 128 + WTERMSIG(st_r);
  return 1;
}
EOF
  "${CC:-cc}" -O2 -Wall -Wextra -Werror -o "$BATS_FILE_TMPDIR/anonpipe" "$BATS_FILE_TMPDIR/anonpipe.c"
}

setup() {
  load ../lib/lab
  LAB_DIR=$BATS_TEST_DIRNAME
  ANONPIPE=$BATS_FILE_TMPDIR/anonpipe
  DUCKDB=${DUCKDB:-duckdb}
  export DUCKDB
  command -v "$DUCKDB" >/dev/null 2>&1 || {
    echo "duckdb is not installed: $DUCKDB" >&2
    return 1
  }
  # Pin the renderer for the whole suite; the agent-mode tests override it explicitly.
  DUCKDB_AGENT_MODE=0
  export DUCKDB_AGENT_MODE
  W=$BATS_TEST_TMPDIR
  # The HOME that DuckDB writes ~/.duckdb into must be inside the test sandbox.
  HOME=$W/home
  export HOME
  mkdir -p "$HOME"
}

# pipe_reopenable: true when an external child in a shell pipeline can open /dev/stdin by path.
# ksh93u+m on Linux joins pipeline stages with socketpair(2), and Linux refuses open(2) on
# /proc/self/fd/N when descriptor N is a socket (ENXIO, or EEXIST under O_CREAT for /dev/stdout).
pipe_reopenable() {
  run_lab_c ': | cat /dev/stdin >/dev/null 2>&1'
  [ "$status" -eq 0 ]
}

# --- agent mode: the renderer is chosen from the environment ------------------------------

@test "an agent variable plus a piped stdout switches the default output to a markdown table" {
  run_lab_c 'AI_AGENT=lab-agent DUCKDB_AGENT_MODE= "$1" -c "select 1 as a" 2>/dev/null' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = $'| a:INTEGER |\n|---|\n| 1 |' ]
}

@test "agent mode announces itself on stderr, not stdout" {
  run_lab_c 'AI_AGENT=lab-agent DUCKDB_AGENT_MODE= "$1" -c "select 1 as a" 2>&1 >/dev/null' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  case $output in
    "duckdb agent mode on: AI_AGENT is set and stdout is not a terminal;"*) ;;
    *) false ;;
  esac
}

@test "-no-agent and DUCKDB_AGENT_MODE=0 each beat the agent variable" {
  run_lab_c 'AI_AGENT=lab-agent DUCKDB_AGENT_MODE= "$1" -no-agent -c "select 1 as a" 2>/dev/null' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  case $output in
    *int32*) ;;
    *) false ;;
  esac
  run_lab_c 'AI_AGENT=lab-agent DUCKDB_AGENT_MODE=0 "$1" -c "select 1 as a" 2>/dev/null' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  case $output in
    *int32*) ;;
    *) false ;;
  esac
}

@test "an explicit output flag keeps auto-detected agent mode off" {
  run_lab_c 'AI_AGENT=lab-agent DUCKDB_AGENT_MODE= "$1" -csv -c "select 1 as a" 2>&1' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = $'a\n1' ]
}

# --- default output on a pipe -------------------------------------------------------------

@test "with no mode flag a piped stdout still gets a box-drawing table, not CSV" {
  run_lab_c '"$1" -c "select 1 as a, null as b" | head -c 3 | od -An -tx1 | tr -d " \n"' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = e2948c ] # U+250C, the top-left corner of the box
  run_lab_c '"$1" -c "select 1 as a, null as b" | cat' inline "$DUCKDB"
  case $output in
    *int32*NULL*) ;;
    *) false ;;
  esac
}

# --- errors and exit status per input path ------------------------------------------------

@test "a stdin script runs past a failing statement and still exits 1" {
  printf 'select 1 as a;\nselec 2;\nselect 3 as c;\n' >"$W/s.sql"
  run_lab_c '"$1" -csv <"$2" 2>/dev/null; echo "rc=$?"' inline "$DUCKDB" "$W/s.sql"
  [ "$status" -eq 0 ]
  [ "$output" = $'a\n1\nc\n3\nrc=1' ]
}

@test "-bail makes a stdin script stop at the first failing statement" {
  printf 'select 1 as a;\nselec 2;\nselect 3 as c;\n' >"$W/s.sql"
  run_lab_c '"$1" -csv -bail <"$2" 2>/dev/null; echo "rc=$?"' inline "$DUCKDB" "$W/s.sql"
  [ "$status" -eq 0 ]
  [ "$output" = $'a\n1\nrc=1' ]
}

@test "-f, .read, and -c stop at the first failing statement" {
  printf 'select 1 as a;\nselec 2;\nselect 3 as c;\n' >"$W/s.sql"
  run_lab_c '"$1" -csv -f "$2" 2>/dev/null; echo "f_rc=$?"
    "$1" -csv -c ".read $2" 2>/dev/null; echo "read_rc=$?"
    "$1" -csv -c "select 1 as a; selec 2; select 3 as c" 2>/dev/null; echo "c_rc=$?"
    "$1" -csv -c "selec 2" -c "select 3 as c" 2>/dev/null; echo "cc_rc=$?"' inline "$DUCKDB" "$W/s.sql"
  [ "$status" -eq 0 ]
  [ "$output" = $'a\n1\nf_rc=1\na\n1\nread_rc=1\na\n1\nc_rc=1\ncc_rc=1' ]
}

@test "-c does not read stdin, -cmd does, and .exit N sets the status" {
  run_lab_c 'echo "select 2 as two" | "$1" -csv -c "select 1 as one"' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = $'one\n1' ]
  run_lab_c 'echo "select 2 as two" | "$1" -csv -cmd "select 1 as one"' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = $'one\n1\ntwo\n2' ]
  run_lab_c '"$1" -c ".exit 3"' inline "$DUCKDB"
  [ "$status" -eq 3 ]
}

@test "a mistyped database name creates a non-empty file, and -readonly refuses to" {
  run_lab_c 'cd "$2" || exit 9
    "$1" typo.db -c "select 1" >/dev/null
    if [ -s typo.db ]; then echo typo-created-with-header; else echo typo-not-created; fi
    "$1" -readonly nofile.db -c "select 1" >/dev/null 2>&1
    echo "readonly_rc=$?"
    if [ -e nofile.db ]; then echo nofile-created; else echo nofile-absent; fi' inline "$DUCKDB" "$W"
  [ "$status" -eq 0 ]
  [ "$output" = $'typo-created-with-header\nreadonly_rc=1\nnofile-absent' ]
}

# --- configuration chatter and line endings -----------------------------------------------

@test "the -init notice goes to stderr and the result to stdout" {
  printf '.mode csv\n.headers off\n' >"$W/rc.sql"
  run_lab_c '"$1" -init "$2" -c "select 1 as a, 2 as b" 2>/dev/null | od -An -tx1 | tr -d " \n"' inline "$DUCKDB" "$W/rc.sql"
  [ "$status" -eq 0 ]
  [ "$output" = 312c320d0a ]
  run_lab_c '"$1" -init "$2" -c "select 1 as a, 2 as b" 2>&1 >/dev/null' inline "$DUCKDB" "$W/rc.sql"
  [ "$status" -eq 0 ]
  case $output in
    *"-- Loading resources from "*) ;;
    *) false ;;
  esac
}

@test ".mode csv ends rows with CRLF but the -csv flag ends them with LF" {
  run_lab_c '"$1" -csv -c "select 1 as a" | od -An -tx1 | tr -d " \n"' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = 610a310a ]
  run_lab_c '"$1" -cmd ".mode csv" -c "select 1 as a" | od -An -tx1 | tr -d " \n"' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = 610d0a310d0a ]
}

# --- output fidelity ----------------------------------------------------------------------

@test "-csv prints NULL as the word NULL while COPY TO csv writes an empty field and quotes the empty string" {
  run_lab_c '"$1" -csv -c "select 1 as a, null as c, '"''"' as e"' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = $'a,c,e\n1,NULL,' ]
  if pipe_reopenable; then
    run_lab_c '"$1" -c "copy (select 1 as a, null as c, '"''"' as e) to '"'/dev/stdout'"' (format csv, header)" | cat' inline "$DUCKDB"
    [ "$status" -eq 0 ]
    [ "$output" = $'a,c,e\n1,,""' ]
  else
    run_lab_c '"$1" -c "copy (select 1 as a, null as c, '"''"' as e) to '"'/dev/stdout'"' (format csv, header)" 2>&1 | cat' inline "$DUCKDB"
    case $output in
      *'Cannot open file "/dev/stdout": File exists'*) ;;
      *) false ;;
    esac
    run_lab_c '"$2" "$1" -c "copy (select 1 as a, null as c, '"''"' as e) to '"'/dev/stdout'"' (format csv, header)" -- cat' inline "$DUCKDB" "$ANONPIPE"
    [ "$status" -eq 0 ]
    [ "$output" = $'a,c,e\n1,,""' ]
  fi
}

@test "-json writes DECIMAL, HUGEINT, and DATE as strings but DOUBLE as a number" {
  run_lab_c '"$1" -json -c "select 1.5 as f, 1.5::double as g, 12345678901234567890123::hugeint as h, date '"'2024-01-02'"' as i, null as c"' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = '[{"f":"1.5","g":1.5,"h":"12345678901234567890123","i":"2024-01-02","c":null}]' ]
}

@test "list mode does not quote a value that contains a newline and csv mode does" {
  run_lab_c '"$1" -list -c "select E'"'l1\\nl2'"' as d"' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = $'d\nl1\nl2' ]
  run_lab_c '"$1" -csv -c "select E'"'l1\\nl2'"' as d"' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = $'d\n"l1\nl2"' ]
}

@test "list mode with explicit 0x1F and 0x1E separators gives unambiguous framing" {
  run_lab_c 'us=$(printf "\037"); rs=$(printf "\036")
    "$1" -list -separator "$us" -newline "$rs" -c "select 1 as a, 2 as b" | od -An -tx1 | tr -d " \n"' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = 611f621e311f321e ]
}

# --- type sniffing ------------------------------------------------------------------------

@test "a column of zero-padded numbers is sniffed as VARCHAR and forcing INTEGER drops the zeros" {
  printf 'zip,n\n00501,1\n02134,2\n' >"$W/zip.csv"
  run_lab_c 'cd "$2" || exit 9
    "$1" -csv -noheader -c "describe select * from '"'zip.csv'"'"
    "$1" -csv -c "select * from read_csv('"'zip.csv'"', columns = {'"'zip': 'INTEGER', 'n': 'BIGINT'"'}, header = true)"' inline "$DUCKDB" "$W"
  [ "$status" -eq 0 ]
  [ "$output" = $'zip,VARCHAR,YES,NULL,NULL,NULL\nn,BIGINT,YES,NULL,NULL,NULL\nzip,n\n501,1\n2134,2' ]
}

@test "a bad value past the sniffed sample passes count(*), and max() fails after printing its header, from a file and from stdin" {
  run_lab_c 'cd "$2" || exit 9
    "$3" 30000 >late.csv
    "$1" -csv -c "select count(*) as n from '"'late.csv'"'"
    echo "count_rc=$?"
    "$1" -csv -c "select max(v) as m from '"'late.csv'"'" 2>err.txt
    echo "max_rc=$?"
    if grep -q "Could not convert string \"oops\" to .BIGINT." err.txt; then echo conversion-error; else echo no-conversion-error; fi
    "$1" -csv -c "select max(v) as m from read_csv('"'/dev/stdin'"')" <late.csv 2>err2.txt
    echo "stdin_rc=$?"
    grep -c "Conversion Error" err2.txt' inline "$DUCKDB" "$W" "$LAB_DIR/late_csv.sh"
  [ "$status" -eq 0 ]
  [ "$output" = $'n\n30001\ncount_rc=0\nm\nmax_rc=1\nconversion-error\nm\nstdin_rc=1\n1' ]
}

@test "sample_size = -1 makes the same file sniff as VARCHAR" {
  run_lab_c 'cd "$2" || exit 9
    "$3" 30000 >late.csv
    "$1" -csv -c "select typeof(any_value(v)) as t, max(v) as m from read_csv('"'late.csv'"', sample_size = -1)"' inline "$DUCKDB" "$W" "$LAB_DIR/late_csv.sh"
  [ "$status" -eq 0 ]
  [ "$output" = $'t,m\nVARCHAR,oops' ]
}

@test "a line over max_line_size is an error that names the 2000000-byte limit" {
  run_lab_c 'cd "$2" || exit 9
    "$3" 3000000 >long.csv
    "$1" -csv -c "select length(a) from '"'long.csv'"'" 2>&1 | grep -c "Maximum line size of 2000000 bytes exceeded"' inline "$DUCKDB" "$W" "$LAB_DIR/long_line.sh"
  [ "$status" -eq 0 ]
  [ "$output" = 1 ]
}

# --- JSON from stdin ----------------------------------------------------------------------

@test "a paginated API body on stdin unnests to rows, and a null owner becomes NULL" {
  local body='{"items":[{"id":1,"tags":["a","b"],"owner":{"name":"ann"}},{"id":2,"tags":[],"owner":{"name":"bob"}},{"id":3,"tags":["c"],"owner":null}],"next":null}'
  local sql="select i.id, i.owner.name as owner, len(i.tags) as ntags from (select unnest(items) as i from read_json('/dev/stdin'))"
  if pipe_reopenable; then
    run_lab_c 'printf "%s\n" "$2" | "$1" -csv -c "$3"' inline "$DUCKDB" "$body" "$sql"
    [ "$status" -eq 0 ]
    [ "$output" = $'id,owner,ntags\n1,ann,2\n2,bob,0\n3,NULL,1' ]
  else
    run_lab_c 'printf "%s\n" "$2" | "$1" -csv -c "$3"' inline "$DUCKDB" "$body" "$sql"
    [ "$status" -ne 0 ]
    case $output in
      *'No files found that match the pattern "/dev/stdin"'*) ;;
      *) false ;;
    esac
    run_lab_c '"$4" printf "%s\n" "$2" -- "$1" -csv -c "$3"' inline "$DUCKDB" "$body" "$sql" "$ANONPIPE"
    [ "$status" -eq 0 ]
    [ "$output" = $'id,owner,ntags\n1,ann,2\n2,bob,0\n3,NULL,1' ]
  fi
}

@test "ignore_errors on NDJSON keeps a NULL row for each malformed line, and the default run fails" {
  run_lab_c 'printf "%s\n" "{\"a\":1}" "{bad" "{\"a\":3}" >"$2/bad.ndjson"
    "$1" -csv -c "select count(*) as n from read_ndjson('"'"'$2/bad.ndjson'"'"')" 2>"$2/err.txt"
    echo "default_rc=$?"
    grep -c "Malformed JSON" "$2/err.txt"
    "$1" -csv -c "select count(*) as n, count(a) as na from read_ndjson('"'"'$2/bad.ndjson'"'"', ignore_errors = true)"' inline "$DUCKDB" "$W"
  [ "$status" -eq 0 ]
  [ "$output" = $'default_rc=1\n1\nn,na\n3,2' ]
}

@test "a JSON object with a duplicate key is an error, not last-one-wins" {
  if pipe_reopenable; then
    run_lab_c 'echo "{\"a\":1,\"a\":2}" | "$1" -csv -c "select * from read_json('"'/dev/stdin'"')" 2>&1 | grep -c "has duplicate key"' inline "$DUCKDB"
    [ "$status" -eq 0 ]
    [ "$output" = 1 ]
  else
    run_lab_c 'echo "{\"a\":1,\"a\":2}" | "$1" -csv -c "select * from read_json('"'/dev/stdin'"')" 2>&1 | grep -c "No files found that match the pattern \"/dev/stdin\""' inline "$DUCKDB"
    [ "$status" -eq 0 ]
    [ "$output" = 1 ]
    run_lab_c '"$3" printf "%s\n" "{\"a\":1,\"a\":2}" -- "$1" -csv -c "select * from read_json('"'/dev/stdin'"')" >/dev/null 2>"$2/err"
      grep -c "has duplicate key" "$2/err"' inline "$DUCKDB" "$W" "$ANONPIPE"
    [ "$status" -eq 0 ]
    [ "$output" = 1 ]
  fi
}

# --- passing shell values -----------------------------------------------------------------

@test "interpolating a shell value into SQL is injectable and getenv() is not" {
  run_lab_c 'V="x'"'"' union select '"'"'owned"
    "$1" -csv -c "select '"'safe'"' as v where '"'a'"' = '"'"'$V'"'"'"
    V=$V "$1" -csv -c "select '"'safe'"' as v where '"'a'"' = getenv('"'V'"')"' inline "$DUCKDB"
  [ "$status" -eq 0 ]
  [ "$output" = $'v\nowned\nv' ]
}

@test "typed_report.sh reports the top keys, and a bad value fails after the header is already out" {
  run_lab_c 'cd "$1" || exit 9
    printf "id,key,val\n" >r.csv
    i=1
    while [ "$i" -le 20 ]; do
      printf "%s,k%s,%s\n" "$i" "$((i % 5))" "$((i % 7))" >>r.csv
      i=$((i + 1))
    done
    "$2" r.csv
    printf "id,key,val\n1,a,2\n2,b,x\n" >bad.csv
    "$2" bad.csv 2>err.txt
    echo "bad_rc=$?"
    grep -c "Could not convert string \"x\" to .BIGINT." err.txt' inline "$W" "$LAB_DIR/typed_report.sh"
  [ "$status" -eq 0 ]
  [ "$output" = $'key,n,s\nk0,4,15\nk1,4,13\nk2,4,10\nkey,n,s\nbad_rc=1\n1' ]
}

# --- safe mode and extension autoload -----------------------------------------------------

@test "-safe refuses file reads, .shell, and getenv, while a plain run executes .shell" {
  printf 'zip,n\n00501,1\n' >"$W/zip.csv"
  run_lab_c 'cd "$2" || exit 9
    "$1" -safe -c "select * from read_csv('"'zip.csv'"')" 2>&1 | grep -c "file system operations are disabled by configuration"
    "$1" -safe -c "select getenv('"'HOME'"')" 2>&1 | grep -c "getenv is disabled through configuration"
    "$1" -safe -c ".shell touch marker" >/dev/null 2>&1
    echo "safe_rc=$?"
    if [ -e marker ]; then echo safe_ran; else echo safe_refused; fi
    "$1" -c ".shell touch marker" >/dev/null 2>&1
    echo "plain_rc=$?"
    if [ -e marker ]; then echo plain_ran; else echo plain_skipped; fi' inline "$DUCKDB" "$W"
  [ "$status" -eq 0 ]
  [ "$output" = $'1\n1\nsafe_rc=1\nsafe_refused\nplain_rc=0\nplain_ran' ]
}

@test "a missing home directory breaks extension install but not local reads" {
  printf 'zip,n\n00501,1\n' >"$W/zip.csv"
  run_lab_c 'cd "$2" || exit 9
    HOME="$2/nohome" "$1" -csv -c "select count(*) as n from '"'zip.csv'"'"
    HOME="$2/nohome" "$1" -c "install httpfs" 2>&1 | grep -c "Can.t find the home directory"' inline "$DUCKDB" "$W"
  [ "$status" -eq 0 ]
  [ "$output" = $'n\n1\n1' ]
}

# --- file locks ---------------------------------------------------------------------------

@test "a writer blocks both a second writer and a -readonly open" {
  run_lab_c 'cd "$2" || exit 9
    "$1" hold.db -c "create table t as select 1 as a" || exit 8
    "$3" rw hold.db 5000 &
    holder=$!
    /bin/sleep 1
    kill -0 "$holder" || echo holder-gone
    msg=$("$1" hold.db -c "select count(*) from t" 2>&1)
    case $msg in *"Conflicting lock is held"*) echo writer-blocked ;; *) echo "writer-not-blocked: $msg" ;; esac
    msg=$("$1" -readonly hold.db -c "select count(*) from t" 2>&1)
    case $msg in *"Conflicting lock is held"*) echo reader-blocked ;; *) echo "reader-not-blocked: $msg" ;; esac
    kill -0 "$holder" || echo holder-gone
    wait' inline "$DUCKDB" "$W" "$LAB_DIR/hold_lock.sh"
  [ "$status" -eq 0 ]
  [ "$output" = $'writer-blocked\nreader-blocked' ]
}

@test "read-only holders share the file with each other and block a writer" {
  run_lab_c 'cd "$2" || exit 9
    "$1" hold.db -c "create table t as select 1 as a" || exit 8
    "$3" ro hold.db 4000 &
    holder=$!
    /bin/sleep 1
    kill -0 "$holder" || echo holder-gone
    "$1" -readonly hold.db -csv -c "select count(*) as n from t"
    msg=$("$1" hold.db -c "select count(*) from t" 2>&1)
    case $msg in *"Conflicting lock is held"*) echo writer-blocked ;; *) echo "writer-not-blocked: $msg" ;; esac
    kill -0 "$holder" || echo holder-gone
    wait' inline "$DUCKDB" "$W" "$LAB_DIR/hold_lock.sh"
  [ "$status" -eq 0 ]
  [ "$output" = $'n\n1\nwriter-blocked' ]
}

# --- pipes, globs, and stdin/stdout paths -------------------------------------------------

@test "duckdb dies of SIGPIPE when the reader closes early" {
  run_lab_c 'rcfile=$1
    { "$2" -csv -c "select range as n from range(100000000)" 2>/dev/null; echo "$?" >"$rcfile"; } | head -n 1
    n=0
    while [ ! -s "$rcfile" ] && [ "$n" -lt 100 ]; do
      sleep 0.1
      n=$((n + 1))
    done
    cat "$rcfile"' inline "$W/rc.txt" "$DUCKDB"
  [ "$status" -eq 0 ]
  first=${output%%$'\n'*}
  rc=${output#*$'\n'}
  [ "$first" = n ]
  case $(lab_shell_family) in
    bash | dash | zsh | zsh-sh | mksh | posh | busybox) [ "$rc" = 141 ] ;;
    ksh93) [ "$rc" = 269 ] ;; # ksh93 reports death by signal N as 256 + N
    yash) [ "$rc" = 397 ] ;;  # yash reports death by signal N as 384 + N
    *) false ;;
  esac
}

@test "duckdb expands globs itself, adds a filename column, and errors on a schema mismatch or no match" {
  run_lab_c 'cd "$2" || exit 9
    mkdir g
    printf "k,v\na,1\n" >g/p1.csv
    printf "k,v\nb,2\n" >g/p2.csv
    "$1" -csv -c "select filename, k, v from '"'g/*.csv'"' order by filename"
    printf "k,w\nc,3\n" >g/p3.csv
    "$1" -csv -c "select * from read_csv('"'g/*.csv'"', union_by_name = true) order by 1"
    "$1" -csv -c "select * from read_csv('"'g/*.csv'"')" 2>&1 | grep -c "Schema mismatch between globbed files"
    "$1" -csv -c "select * from '"'g/*.nope'"'" 2>&1 | grep -c "Catalog Error"' inline "$DUCKDB" "$W"
  [ "$status" -eq 0 ]
  [ "$output" = $'filename,k,v\ng/p1.csv,a,1\ng/p2.csv,b,2\nk,v,w\na,1,NULL\nb,2,NULL\nc,NULL,3\n1\n1' ]
}

@test "COPY TO /dev/stdout streams a Parquet file, and read_parquet on a pipe is refused" {
  if pipe_reopenable; then
    run_lab_c '"$1" -c "copy (select 1 as a) to '"'/dev/stdout'"' (format parquet)" | head -c 4' inline "$DUCKDB"
    [ "$status" -eq 0 ]
    [ "$output" = PAR1 ]
    run_lab_c 'cd "$2" || exit 9
      "$1" -c "copy (select 1 as a) to '"'p.parquet'"' (format parquet)" || exit 8
      cat p.parquet | "$1" -csv -c "select * from read_parquet('"'/dev/stdin'"')" 2>&1 | grep -c "Reading parquet files from a FIFO stream is not supported"
      "$1" -csv -c "select * from '"'p.parquet'"'"' inline "$DUCKDB" "$W"
    [ "$status" -eq 0 ]
    [ "$output" = $'1\na\n1' ]
  else
    run_lab_c '"$1" -c "copy (select 1 as a) to '"'/dev/stdout'"' (format parquet)" 2>&1 | cat' inline "$DUCKDB"
    case $output in
      *'Cannot open file "/dev/stdout": File exists'*) ;;
      *) false ;;
    esac
    run_lab_c 'cd "$2" || exit 9
      magic=$("$3" "$1" -c "copy (select 1 as a) to '"'/dev/stdout'"' (format parquet)" -- head -c 4 2>/dev/null)
      printf "%s\n" "$magic"
      "$1" -c "copy (select 1 as a) to '"'p.parquet'"' (format parquet)" || exit 8
      "$3" cat p.parquet -- "$1" -csv -c "select * from read_parquet('"'/dev/stdin'"')" 2>err.txt
      grep -c "Reading parquet files from a FIFO stream is not supported" err.txt
      "$1" -csv -c "select * from '"'p.parquet'"'"' inline "$DUCKDB" "$W" "$ANONPIPE"
    [ "$status" -eq 0 ]
    [ "$output" = $'PAR1\n1\na\n1' ]
  fi
}

@test "stdin works for Parquet and for repeated reads only when it is a seekable file, not a pipe" {
  if pipe_reopenable; then
    run_lab_c 'cd "$2" || exit 9
      "$1" -c "copy (select 1 as a) to '"'p.parquet'"' (format parquet)" || exit 8
      "$1" -csv -c "select * from read_parquet('"'/dev/stdin'"')" <p.parquet
      printf "k,v\na,1\nb,2\n" >two.csv
      q="select count(*) as n from read_csv('"'/dev/stdin'"') x, read_csv('"'/dev/stdin'"') y"
      cat two.csv | "$1" -csv -c "$q"
      "$1" -csv -c "$q" <two.csv
      "$1" -csv -c "select count(*) as n from read_csv('"'/dev/fd/3'"')" 3<two.csv' inline "$DUCKDB" "$W"
    [ "$status" -eq 0 ]
    [ "$output" = $'a\n1\nn\n0\nn\n4\nn\n2' ]
  else
    run_lab_c 'cd "$2" || exit 9
      "$1" -c "copy (select 1 as a) to '"'p.parquet'"' (format parquet)" || exit 8
      "$1" -csv -c "select * from read_parquet('"'/dev/stdin'"')" <p.parquet
      printf "k,v\na,1\nb,2\n" >two.csv
      q="select count(*) as n from read_csv('"'/dev/stdin'"') x, read_csv('"'/dev/stdin'"') y"
      cat two.csv | "$1" -csv -c "$q" 2>sock.err
      grep -c "No files found that match the pattern \"/dev/stdin\"" sock.err
      "$3" cat two.csv -- "$1" -csv -c "$q"
      "$1" -csv -c "$q" <two.csv
      "$1" -csv -c "select count(*) as n from read_csv('"'/dev/fd/3'"')" 3<two.csv' inline "$DUCKDB" "$W" "$ANONPIPE"
    [ "$status" -eq 0 ]
    [ "$output" = $'a\n1\n1\nn\n0\nn\n4\nn\n2' ]
  fi
}
