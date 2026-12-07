---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/openssh/openssh-portable/V_10_6_P2/ssh.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/V_10_6_P2/session.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/V_10_6_P2/clientloop.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/V_10_6_P2/packet.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/V_10_6_P2/defines.h"
  - "https://www.rfc-editor.org/rfc/rfc4254.txt"
  - "https://man.openbsd.org/ssh.1"
  - "https://man.openbsd.org/sshd.8"
  - "https://man.openbsd.org/sshd_config.5"
  - "https://man.openbsd.org/ssh_config.5"
  - "https://man.openbsd.org/scp.1"
  - "https://www.openssh.com/txt/release-9.0"
  - "https://www.openssh.com/txt/release-9.6"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/printf.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://sources.debian.org/data/main/b/bash/5.2.37-2/debian/patches/deb-bash-config.diff"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://raw.githubusercontent.com/git/git/master/quote.c"
  - "https://raw.githubusercontent.com/git/git/master/connect.c"
  - "https://raw.githubusercontent.com/RsyncProject/rsync/master/NEWS.md"
  - "https://nvd.nist.gov/vuln/detail/CVE-2017-1000117"
  - "https://nvd.nist.gov/vuln/detail/CVE-2017-9800"
  - "https://nvd.nist.gov/vuln/detail/CVE-2020-15778"
  - "https://nvd.nist.gov/vuln/detail/CVE-2023-51385"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/V_10_6_P2/configure.ac"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/V_10_6_P2/sftp-client.c"
  - "https://raw.githubusercontent.com/RsyncProject/rsync/master/compat.c"
  - "https://raw.githubusercontent.com/git/git/master/pkt-line.c"
---

# SSH Remote Command Quoting

> [!summary] Claim
> `ssh host cmd args...` does not send an argument vector: the client joins the arguments with single spaces into one string, and the server's login shell parses that string a second time with `SHELL -c`, so every remote command crosses two shell parses and any data that must stay one word needs one extra layer of quoting per parse or must travel on stdin instead.

Part of [Networking and SSH from the Shell](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the ssh client appends its command operands separated by one space (`ssh.c`, `main`), sends the result as the single string of an RFC 4254 `exec` request, and `sshd` runs the user's login shell as `SHELL -c STRING` (`session.c`, `do_child`), so the local shell parses once and the remote shell parses again.
- Rule: build the remote command as one string and quote every untrusted word with POSIX single quotes (`'` becomes `'\''`) once per remote parse, or send the data on stdin (a script for `sh -s`, NUL-delimited records for `xargs -0`) so that the command text is a fixed constant.
- Trap: `ssh host cmd 'a b'` and `ssh host "echo $VAR"` look safe and are not, because the local quotes vanish before the join and the double-quoted `$VAR` is expanded by the local shell.
- Portability: the join and the `-c` string are the same everywhere, but the remote login shell is whatever `/etc/passwd` names, and `$'...'`, `printf '%q'`, history-style `!` handling, and `$?` differ between bash, zsh, dash, tcsh, and fish.
- When not to use it: for anything with structure (nested data, many arguments, secrets, more than a few hundred bytes of logic), ship a script or a program and run it with a constant command, use `sftp` or an agent API, or use a tool that owns the quoting (see [[Fleet-Fan-Out-pssh-and-ansible-ad-hoc]]).

## Mental model

```mermaid
flowchart LR
  A["Local shell<br/>parse 1: quotes, expansions<br/>produces argv: ssh host w1 w2 w3"] --> B["ssh client main<br/>joins w1 w2 w3<br/>with single spaces"]
  B --> C["One string<br/>SSH_MSG_CHANNEL_REQUEST<br/>exec, string command"]
  C --> D["sshd session_exec_req<br/>do_exec, do_child"]
  D --> E["execve login shell<br/>argv: shell0, -c, string"]
  E --> F["Remote shell<br/>parse 2: quotes, expansions<br/>produces argv of the program"]
  F --> G["Remote program"]
  H["stdin channel<br/>bytes, never parsed"] -.-> G
```

The local shell does its normal job and hands `ssh` an argument vector, with all quotes removed and all `$` expansions already done.
The ssh client has no notion of which words were quoted: it concatenates the operands after the host with one space between each and puts the resulting bytes into the `exec` request.
The protocol carries one string, not an array, so `sshd` cannot recover the original words; it passes the string as the third argument of `SHELL -c`, and the remote shell tokenizes, expands, splits, globs, and unquotes it as if a person had typed it.
Only after that second parse does the target program receive an argv.
The dashed arrow is the way out of the problem: the stdin channel carries bytes that no shell parses, so data sent there needs no quoting at all.

## How it works

### Step 1: the local shell (parse 1)

The local shell runs word expansion and quote removal on `ssh host printf %s 'a b'` exactly as for any command (POSIX.1-2024 XCU 2.6, 2.2).
`ssh` is then started with an ordinary argv; by the time `main` runs, quotes are gone and `a b` is one operand that contains a space.
Whether the local shell field-splits unquoted expansions is irrelevant to the final string in most cases, because the join puts a space between operands anyway: native zsh keeps `$cmd` as one operand where bash splits it, and both produce the same remote string unless the value has runs of spaces or glob characters.

### Step 2: option parsing and the join in the client

OpenSSH's `ssh.c` parses options with `getopt`, takes the first non-option word as `[user@]host` (or an `ssh://` URI), and then jumps back to `again` to parse options that follow the host, unless a `--` was seen (`opt_terminated`) (openssh-portable V_10_6_P2 `ssh.c`, `main`).
So `ssh host -v ls` passes `-v` to ssh, not to `ls`; measured here, `ssh 127.0.0.1 -v 'echo hi'` produced debug output (61 lines of `debug1`), and `ssh 127.0.0.1 -- echo hi` ran `echo hi` remotely.
Everything left in `av` is the command.
The code is:

```c
for (i = 0; i < ac; i++) {
    if ((r = sshbuf_putf(command, "%s%s",
        i ? " " : "", av[i])) != 0)
        fatal_fr(r, "buffer error");
}
```

The comment above it states the only limit: "There is no limit on the length of the command, except by the maximum packet size."
The ssh(1) manual says the same thing in prose: "If supplied, the arguments will be appended to the command, separated by spaces, before it is sent to the server to be executed."
Consequences that follow from this loop alone:

- An empty operand contributes zero bytes between two spaces, so `ssh host cmd '' x` sends `cmd  x`, and the remote program sees one argument, not two (lab test 2).
- A trailing empty operand leaves a trailing space that the remote shell ignores.
- An operand that contains a newline puts a newline into the string, which a shell treats as a command separator (lab test 9).
- `ssh host` with no operands sends no command, requests a login shell, and allocates a tty; the `RemoteCommand` keyword in `ssh_config` is the config-file spelling of the command, "executed with the user's shell" (ssh_config(5)), and `ssh.c` refuses both at once with "Cannot execute command-line and remote command."

Before the join the client validates the hostname and the user name taken from the command line (`ssh_valid_ruser`, `ssh_valid_hostname` in `main`); OpenSSH 9.6 added the shell-metacharacter ban for command-line names after CVE-2023-51385 (release-9.6 notes).

### Step 3: the wire format

RFC 4254 section 6.5 defines the request: `byte SSH_MSG_CHANNEL_REQUEST`, `uint32 recipient channel`, `string "exec"`, `boolean want reply`, `string command`.
The text says only: "This message will request that the server start the execution of the given command.
The 'command' string may contain a path.
Normal precautions MUST be taken to prevent the execution of unauthorized commands."
There is no argv in the protocol, no quoting convention, and no statement of which interpreter parses the string; that is left to the server.
The `shell` request starts the user's shell without a command, and the `subsystem` request names a protocol (for example `sftp`); RFC 4254 6.5 also notes that because the user's shell may be used to start a subsystem, "spurious output from the shell may be filtered out", which is the root of the rc-file output problem below.

### Step 4: the server (parse 2)

`sshd` receives the request in `session_exec_req`, which reads the string with `sshpkt_get_cstring` and calls `do_exec` (openssh-portable V_10_6_P2 `session.c`).
`do_exec` first checks for forced commands: if `ForceCommand` is configured or the authorized key carries `command=`, the original string is saved as `original_command`, the forced command replaces it, and `original_command` is exported as `SSH_ORIGINAL_COMMAND` in `do_setup_env`.
sshd_config(5) says a `ForceCommand` "is invoked by using the user's login shell with the -c option" and that the client's string is available in `SSH_ORIGINAL_COMMAND`; measured here with a throwaway `ForceCommand`, `ssh host echo 'a b' "it's"` set `SSH_ORIGINAL_COMMAND` to `echo a b it's`, the already-joined string, and `ssh host` with no command left it empty.
Then `do_child` picks the shell and builds argv:

```c
shell = (pw->pw_shell[0] == '\0') ? _PATH_BSHELL : pw->pw_shell;
...
argv[0] = (char *) shell0;
argv[1] = "-c";
argv[2] = (char *) command;
argv[3] = NULL;
execve(shell, argv, env);
```

`_PATH_BSHELL` is `/bin/sh` (`defines.h`), used only when the passwd entry has an empty shell.
`shell0` is the basename of the shell, so `$0` inside the remote command is `zsh` or `bash`, not a path; when there is no command the first character of argv[0] is `-`, which is how a login shell is signalled.
Measured here (macOS, OpenSSH_10.6p2, login shell `/bin/zsh`), `ssh 127.0.0.1 'echo "0=$0 SHELL=$SHELL"'` printed `0=zsh SHELL=/bin/zsh`, and `ps` showed the process as `zsh -c echo "0=$0 ..."`.
POSIX defines `-c` as: "Read commands from the command_string operand." and "No commands shall be read from the standard input." (POSIX.1-2024 XCU sh, `-c`).
For a shell that is not POSIX, the meaning of the string is whatever that shell defines.

### Step 5: what the remote shell does with the string

The string goes through the whole of POSIX.1-2024 XCU 2.2 and 2.3 to 2.6: token recognition, quote handling, then tilde, parameter, command, and arithmetic expansion, field splitting, pathname expansion, and quote removal.
Everything the local shell protected is gone, so each shell-special character in the data is live again unless it was re-quoted.
POSIX 2.2 lists the characters that must be quoted to represent themselves: `|`, `&`, `;`, `<`, `>`, `(`, `)`, `$`, the backquote, `\`, `"`, `'`, space, tab, and newline.
It adds that `*`, `?`, `[`, `]`, `^`, `-`, `!`, `#`, `~`, `=`, `%`, `{`, `,`, and `}` might need quoting depending on context (POSIX.1-2024 XCU 2.2).
Single quotes preserve every character literally and cannot contain a single quote (POSIX.1-2024 XCU 2.2.2), so the only way to include one is to close the quote, add an escaped quote, and reopen: `'\''`.
That identity is why a quoting function is five lines long.

### Step 6: quoting is composition, one level per parse

If the string is parsed by `k` shells in sequence, the data must be quoted `k` times, innermost first.
Each `ssh` hop is a parse; so is `sudo sh -c '...'`, `su -c`, `bash -c`, `docker exec sh -c`, and `eval`.
For two ssh hops, the inner command is quoted for the second host, and that whole string is quoted again as one word for the first host (lab test 10: the once-quoted form delivers `3 args: <a> <b> <c>`, the twice-quoted form delivers `2 args: <a b> <c>`).
For a word with length `L` and `q` single quotes, one level of single quoting produces `L + 3q + 2` bytes, because each quote becomes four bytes (`'\''`) and two quotes wrap the word; for the 3-quote word `'''` that is 14 bytes (`''\'''\'''\'''`), and nested levels multiply the quote count, so deeply nested quoting of quote-heavy data grows exponentially in the nesting depth.

### Step 7: what happens before the command runs

The server builds the child environment in `do_setup_env`: `USER`, `LOGNAME`, `HOME`, `SHELL`, `SSH_CONNECTION`, and `PATH`.
The default `PATH` is `_PATH_STDPATH`, whose fallback in `defines.h` is `/usr/bin:/bin:/usr/sbin:/sbin`; portable OpenSSH's `configure` usually overrides it with `USER_PATH` (the system's own `_PATH_STDPATH`, or `--with-default-path`, plus the directory holding `ssh` itself), and root gets `SUPERUSER_PATH` instead (openssh-portable V_10_6_P2 `configure.ac`, `session.c`); a shell's startup files can replace it, as the zsh on the measuring host did.
A non-interactive `-c` shell reads fewer startup files than a login shell, with large differences between shells:

- bash 5.3 reads `~/.bashrc` for a `-c` command only if it was built with `SSH_SOURCE_BASHRC` and `SSH_CLIENT` or `SSH2_CLIENT` is in the environment, or if standard input is a network socket, and in both cases only when `SHLVL` is below 2 (bash-5.3 `shell.c`, `run_startup_files`, using `isnetconn` and `shell_level < 2`); upstream's `config-top.h` has the define commented out, and Debian's patch `deb-bash-config.diff` (bash 5.2.37-2) turns it on, so the same login shell behaves differently on Debian and on a source build.
- Any text an rc file prints goes to the same stdout as the command, which breaks protocols that run over the exec channel (legacy `scp`, `rsync`, `git`, `sftp` via the shell); RFC 4254 6.5 advises subsystem protocols to start with a "magic cookie" for exactly this reason, to tell them apart from "arbitrary output generated by shell initialization scripts".

### Step 8: stdin, exit status, and signals

After the exec request the channel carries stdin, stdout, and stderr as raw bytes; nothing on it is parsed.
The client reads its own stdin and forwards it unless `-n` was given.
ssh(1) describes `-n` as: "Redirects stdin from /dev/null (actually, prevents reading from stdin). This must be used when ssh is run in the background."
This is why `ssh` inside `while read` swallows the rest of the input: the client reads the loop's stdin to forward it.
Measured here with a three-line host list and a real `ssh`, the loop without `-n` printed only `host=h1`, and the loop with `-n` printed all three.
The exit status comes back as an `exit-status` channel request that `clientloop.c` stores in `exit_status` (initialized to -1) and returns; if the remote process dies by signal, `session_exit_message` sends `exit-signal`, which this client does not handle, so the status stays -1 and the process exits 255.
ssh(1): "ssh exits with the exit status of the remote command or with 255 if an error occurred."
Measured here: `exit 7` gave 7, `kill -9 $$` on the remote gave 255, and a refused connection gave 255, so a 255 from ssh is ambiguous between a transport error and a remote command that died from a signal or exited 255.

### The same bug in other tools

- `git` builds `git-upload-pack 'path'` with `sq_quote_buf`, which wraps in single quotes, rewrites `'` as `'\''`, and also rewrites `!` as `'\!'` so that csh-family login shells do not run history substitution; it refuses hosts and paths that look like options (`looks_like_command_line_option`) (git `quote.c`, `connect.c`, `git_connect` and `fill_ssh_args`).
- Legacy `scp` passes remote file names through the remote shell, which needed double quoting of metacharacters.
  OpenSSH 9.0 switched `scp` to SFTP by default, and its notes describe the old behavior: "requiring double quoting of shell meta-characters in file names ... otherwise they could be interpreted as shell commands on the remote side" (release-9.0 notes); `scp -O` brings the legacy protocol back.
- `rsync` 3.2.4 (15 Apr 2022) started backslash-escaping shell-active characters, including spaces, in arguments sent to the remote shell, so `rsync -aiv host:'a simple file.pdf' .` works without extra quoting; the older `--protect-args` (`-s`) option, which sends the arguments over the rsync protocol instead of the remote shell, predates it and was renamed `--secluded-args` in rsync 3.2.6 (9 Sep 2022), with the old names still accepted (rsync NEWS).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Maximum SSH packet (`PACKET_MAX_SIZE`) | 262144 bytes (256 KiB) | openssh-portable V_10_6_P2 `packet.c`, line 98 |
| Longest `exec` command string accepted by sshd | 262121 bytes; 262122 fails with "Connection reset by peer" | measured by hand on 2026-11-28: OpenSSH_10.6p2 client and server on loopback, macOS arm64, default ciphers; not part of the lab; the arithmetic matches 262144 minus 19 bytes of packet framing and 4 bytes of minimum padding |
| Per-argument limit for `execve` on Linux (`MAX_ARG_STRLEN`) | 32 pages, 131072 bytes with 4 KiB pages | Linux `include/uapi/linux/binfmts.h`; execve(2) |
| Consequence: a Linux server | a command between 128 KiB and 256 KiB passes sshd but the `execve` of `SHELL -c STRING` can fail with `E2BIG` | derived from the two rows above; not measured here |
| Total `execve` argument and environment size, macOS host | `getconf ARG_MAX` printed 1048576 | measured 2026-11-28, macOS 27.3.0 arm64 |
| Argument slots in sshd's shell argv | 3 used (`shell0`, `-c`, string), `ARGV_MAX` is 10 | `session.c`, `do_child` |
| Default sshd `PATH` | `/usr/bin:/bin:/usr/sbin:/sbin` as the fallback; `configure` usually substitutes the system default plus the `ssh` binary directory, and root gets `SUPERUSER_PATH` | `defines.h`, `_PATH_STDPATH`; `configure.ac`, `USER_PATH` (as of V_10_6_P2) |
| Size of one level of single quoting | `L + 3q + 2` bytes for length `L` and `q` single quotes | derived from `'\''`; checked on `'''` (14 bytes) by lab test 6 |
| Client exit status on any ssh error, or remote death by signal | 255 | ssh(1); `clientloop.c`; measured here (`kill -9 $$` gave 255) |
| Remote shell `$0` for `ssh host cmd` | basename of the passwd shell, for example `zsh` | `session.c`, `do_child`; measured here |

## Portability

The lab models the client join and the server's `SHELL -c` with the shell under test as both ends, so each cell below is about a shell acting as the local shell and the remote login shell.
Cells marked "lab" are asserted by `ssh-quoting.bats`; I ran the 15 tests only on bash 5.3.15, bash 3.2.57 (including as `/bin/sh`), zsh 5.9.2 native and `--emulate sh`, dash 0.5.13.5, and ksh93u+ 2012-08-01 on macOS arm64, and all passed there.
The full shell-matrix run of this lab has not happened yet (as of 2026-11), so the mksh, yash, posh, and BusyBox ash rows rest on the lab's assertions plus two independent checks: the `$'...'` behavior of those shells was measured in the shell matrix (posh 0.14.1 keeps a literal `$`, BusyBox 1.37.0 ash, mksh, and yash expand `\n`), and `sq_quote` was run by hand on Debian mksh and posh and Alpine BusyBox ash, producing `'it'\''s'` and `''\'''\'''\'''` as on the other shells.

| Shell | `sq_quote` round trip, lab tests 6, 7, 8, 10 | Remote command `$'a\nb'`, lab test 15 |
|---|---|---|
| POSIX sh | required by POSIX.1-2024 XCU 2.2.2 | required since POSIX.1-2024 XCU 2.2.4 |
| macOS bash 3.2 | lab | newline (lab) |
| current bash (5.3) | lab | newline (lab) |
| zsh native | lab | newline (lab) |
| zsh `--emulate sh` | lab | newline (lab) |
| dash | lab | dash 0.5.12 leaves a literal `$` and prints `$a\nb` (matrix measurement); dash 0.5.13.5 here prints a newline; the lab asks the shell itself which one it is |
| ksh93 | lab | newline (lab) |
| mksh | lab | newline (lab) |
| yash | lab | newline (lab) |
| posh | lab | `$a\nb`, literal `$` kept (lab) |
| BusyBox ash | lab | newline (lab; BusyBox 1.37.0 supports `\n`) |

Utilities and builtins that matter for the alternatives:

| Item | Result |
|---|---|
| `xargs -0` | specified in POSIX.1-2024 XCU xargs; lab test 14 asserts it against the `xargs` on `PATH` (macOS BSD `xargs` passed here; GNU and BusyBox are for the matrix) |
| `sh -s` with operands | POSIX.1-2024 XCU sh: `-s` reads commands from stdin and the operands become positional parameters; lab test 13 |
| `printf '%q'` | not in POSIX.1-2024 XCU printf (only `b` is added); measured here: bash 3.2.57 and 5.3.15 and zsh 5.9.2 print `a\ b` and `it\'s`, ksh93u+ prints `'a b'` and `$'it\'s'`, dash 0.5.13.5 fails with "invalid directive"; measured in the shell matrix images (as of 2026-11): mksh and posh have no `printf` builtin, so Debian's GNU coreutils 9.7 `/usr/bin/printf` runs and prints `'a b'` and `"it's"`, yash 2.58.1 fails with ``printf: `q' is not a valid conversion specifier``, and BusyBox 1.37.0 ash fails with "invalid format" |
| bash `printf '%q'` with a newline | prints `$'a\nb'`, because `printf.def` calls `ansic_quote` when `ansic_shouldquote` is true; `%#q` prints single-quoted words (`'a b'`, `'it'\''s'`) but still `$'a\nb'` for control characters (bash 5.3.15, measured) |
| bash `${x@Q}` | `'it'\''s'` in bash 5.3.15; "bad substitution" in bash 3.2.57 and ksh93u+ (measured) |
| zsh `${(q)x}` and `${(qq)x}` | `it\'s\ a` and `'it'\''s a'` (zsh 5.9.2, measured) |
| Native zsh | does not split an unquoted `$cmd`; after the ssh join the string is usually identical (shell matrix) |

Remote login shells that are not POSIX (measured by hand on 2026-11-28, tcsh 6.21 as macOS `/bin/csh -c`, and fish 4.9.3; not part of the POSIX shell matrix because `run-matrix.sh` only drives POSIX-family shells and the matrix images do not install `tcsh`):

| Probe given to `SHELL -c` | tcsh 6.21 | fish 4.9.3 |
|---|---|---|
| `printarg 'it'\''s' 'a b'` | 2 args, correct | 2 args, correct |
| `printarg 'a!b'` | "Event not found." (history substitution inside single quotes) | not applicable |
| `printarg 'a\!b'` | passes `a!b` | not measured |
| newline inside single quotes | "Unmatched '''." | not measured |
| `false; echo $?` | prints 1 | error: "$? is not the exit status. In fish, please use $status." |
| `printarg '$(echo hi)'` | not measured | literal `$(echo hi)`, correct |

## Worked example

[lab](../labs/11-ssh-remote-command-quoting/)

The lab contains `fakessh.sh`, a model of the two string steps with the shell under test as the remote shell, `sq.sh` with `sq_quote` and `sq_cmd`, probes `printarg.sh`, `showargs.sh`, `roundtrip.sh`, and `nested.sh`, and `ssh-quoting.bats`.
It uses no network; the real-ssh figures in this note come from a throwaway loopback `sshd` that I started by hand, bounded by a timer, and stopped.
The model drains finite stdin even if the remote command exits without reading it.
The excerpt shows the command join and the `-n` path in `fakessh.sh`.

```sh
cmd=
n=0
for a in "$@"; do
  if [ "$n" -gt 0 ]; then
    cmd="$cmd $a"
  else
    cmd=$a
  fi
  n=$((n + 1))
done
eval "$rsh -c \"\$cmd\"" </dev/null
```

Simplified excerpt of `sq.sh`:

```sh
sq_quote() {
  sq_rest=$1
  sq_out=
  sq_q=\'
  sq_repl="'\\''"
  while :; do
    case $sq_rest in
      *"$sq_q"*)
        sq_out=$sq_out${sq_rest%%"$sq_q"*}$sq_repl
        sq_rest=${sq_rest#*"$sq_q"}
        ;;
      *) break ;;
    esac
  done
  printf "'%s'" "$sq_out$sq_rest"
}
```

Run from the lab directory (output captured once under macOS `/bin/sh`, bash 3.2.57 in POSIX mode, on 2026-11-28; it is also what the lab asserts):

```sh
$ ./fakessh.sh -n host ./showargs.sh 'a b' c
3 args: <a> <b> <c>

$ . ./sq.sh
$ ./fakessh.sh -n host "$(sq_cmd ./showargs.sh 'a b' '' "it's" '$HOME' '*' 'x;y')"
6 args: <a b> <> <it's> <$HOME> <*> <x;y>

$ ./nested.sh
once: 3 args: <a> <b> <c>
twice: 2 args: <a b> <c>

$ mkdir scratch && ./roundtrip.sh "$PWD/scratch"
plain quoted=ok naive=ok
space quoted=ok naive=BAD
empty quoted=ok naive=BAD
squote quoted=ok naive=BAD
three-squotes quoted=ok naive=BAD
dquote quoted=ok naive=BAD
semicolon quoted=ok naive=BAD
dollar-paren quoted=ok naive=BAD
backtick quoted=ok naive=BAD
backslash quoted=ok naive=BAD
hash quoted=ok naive=BAD
tilde quoted=ok naive=BAD
bang quoted=ok naive=ok
dash-n quoted=ok naive=ok
leading-space quoted=ok naive=BAD
tab quoted=ok naive=BAD
newline quoted=ok naive=BAD
trailing-newline quoted=ok naive=BAD
star quoted=ok naive=BAD
redirect quoted=ok naive=BAD
```

The same effect with a real client and server (measured by hand, OpenSSH_10.6p2 on loopback, remote login shell `/bin/zsh`), with `PA` the absolute path of a script that prints `N args: <...>`:

```sh
$ ssh host "$PA" 'a b' c
3 args: <a> <b> <c>
$ ssh host "$PA" "'a b'" c
2 args: <a b> <c>
$ ssh host "$PA" '' x
1 args: <x>
$ ssh host 'echo "[${SSH_CONNECTION%% *}]"'
[127.0.0.1]
$ ssh host "echo \"[${SSH_CONNECTION%% *}]\""
[]
$ printf '%s\0' 'a b' "it's" '$x' | ssh host "xargs -0 $PA"
3 args: <a b> <it's> <$x>
```

## Pitfalls

> [!warning] The join re-splits what the local shell protected
> Trigger: `ssh host touch "$file"` or `ssh host ls 'my dir'`.
> Symptom: the remote shell sees `touch my file`; two files are created, or `ls` reports two missing paths; lab test 1 and the real run above show `3 args: <a> <b> <c>`.
> Fix: build one string with `sq_quote` for each untrusted word, for example `ssh host "touch $(sq_quote "$file")"`, or send the name on stdin.

> [!warning] Double quotes expand locally, single quotes expand remotely
> Trigger: `ssh host "echo $HOME"` or `ssh host "cd $dir && make"` with the intent of using remote values, or `ssh host 'echo $dir'` with the intent of using local ones.
> Symptom: the local `$HOME` is pasted into the string, so the remote command runs with the wrong user's path; the second form prints an empty line (lab test 5; real run: `[127.0.0.1]` versus `[]`).
> Fix: decide per variable which side owns it; pass local values through `sq_quote`, and write remote-side expansions inside single quotes.

> [!warning] A newline in an argument is a command
> Trigger: a value read from a file or a user field that contains a newline, spliced into the command.
> Symptom: the remote shell runs the text before the newline and then the text after it as a second command; real run: `ssh host "$PA" $'a\nb'` printed `1 args: <a>` and zsh reported "command not found: b"; lab test 9 shows exit status 127.
> Fix: single-quote it (newlines are literal inside single quotes in POSIX shells; csh-family shells reject them, so use stdin there), or reject newlines at the boundary.

> [!warning] ssh eats the stdin of a loop
> Trigger: `while read h; do ssh "$h" uptime; done < hosts`.
> Symptom: only the first host is processed, with no error; measured with a real client: the loop printed only `host=h1` for a three-line file (lab test 11 models it).
> Fix: `ssh -n`, or `ssh ... </dev/null`, or read the host list on another descriptor (`read -r h <&3` with `3< hosts`).

> [!warning] An unquoted here-document is expanded locally
> Trigger: `ssh host sh -s <<EOF` with `$var` or a command substitution in the body.
> Symptom: the body arrives with the local values substituted, so remote variables are empty or wrong; real run: `unquoted: V=local` versus `quoted: V=remote` (lab test 12).
> Fix: `<<'EOF'` for a script that must be taken literally; pass values as quoted operands of `sh -s --`.

> [!warning] One level of quoting for two parses
> Trigger: `ssh jump "ssh target cmd 'a b'"`, `ssh host sudo sh -c "cmd 'a b'"`, `ssh host "su -c ..."`.
> Symptom: the first shell consumes the quotes and the second splits the data; real run through two hops: `3 args: <a> <b> <c>` instead of `2 args: <a b> <c>` (lab test 10).
> Fix: count the parses and quote that many times, building the string inside-out with `sq_cmd`; prefer `ProxyJump` over a nested command (see [[SSH-Config-and-ProxyJump]]), and avoid `sh -c` wrappers when `sudo cmd args` takes an argv.

> [!warning] The login shell is not sh
> Trigger: a remote account whose shell is tcsh or fish (or nushell, or a restricted shell).
> Symptom: tcsh fails on `'a!b'` with "Event not found." and on a newline inside single quotes with "Unmatched '''."; fish rejects `$?`; a bash `printf '%q'` result containing `$'..'` is a syntax error or a literal `$` in dash and posh.
> Fix: keep the command string to a fixed, metacharacter-free form such as `sh -s -- ARGS` or `exec sh -s`, and send the real script on stdin; where quoting must be in the string, use git's variant that also rewrites `!` as `'\!'`.

> [!warning] Startup files that print
> Trigger: `echo` or a banner in `~/.bashrc` or `~/.zshenv`, where bash is built with `SSH_SOURCE_BASHRC` (Debian) or stdin is a socket.
> Symptom: extra bytes at the start of stdout.
> Protocols that run over the exec channel fail when the stream starts with junk.
> Measured with a fake `ssh` that prints `Welcome banner` and then runs the command locally (as of 2026-11): `git ls-remote` over `ssh://` died with `fatal: protocol error: bad line length character: Welc`, and `scp` in its default SFTP mode died with `Received message too long 1466264675` followed by `Ensure the remote shell produces no output for non-interactive sessions.`, which is the text in OpenSSH 10.6p2 `sftp-client.c`.
> Classic rsync prints `protocol version mismatch -- is your shell clean?` (rsync `compat.c`; not run here, because the macOS host `rsync` is openrsync, which reports a different error).
> Plain scripts also capture the junk in their output.
> Fix: guard rc files with an interactivity test, and never rely on stdout of `ssh host cmd` being only the command's output without checking the remote account.

> [!warning] Names that look like options or contain metacharacters
> Trigger: a host, user, or path taken from a URL, a `.gitmodules` file, or user input, such as `ssh://-oProxyCommand=...`.
> Symptom: the first is the 2017 class of bug, CVE-2017-1000117 (git, crafted `ssh://` URL in `.gitmodules` runs any program) and CVE-2017-9800 (Subversion, crafted `svn+ssh://` URL runs a shell command); the second is CVE-2023-51385 (OpenSSH before 9.6, user or host names with shell metacharacters reaching `ProxyCommand`, `LocalCommand`, or `Match exec` through `%u` and `%h`).
> Fix: pass `--` before the host, reject names beginning with `-` (git does: "strange hostname ... blocked"), use OpenSSH 9.6 or later, and quote tokens in config.
> ssh_config(5) says tokens are "expanded without quoting or escaping of shell characters" and that ensuring they are safe is the user's responsibility.

> [!warning] Legacy scp and file names
> Trigger: `scp host:'a b' .` or a file name containing a backtick, with `scp -O` or an OpenSSH before 9.0.
> Symptom: the remote shell parses the name; CVE-2020-15778 records command injection through backticks in the destination argument in OpenSSH through 8.3p1 (the vendor treated the behavior as intentional, and the NVD entry is marked disputed).
> Fix: use the default SFTP mode of OpenSSH 9.0 or later, which no longer requires double quoting; do not combine `-O` with untrusted names.

> [!warning] Exit status 255 is overloaded
> Trigger: scripts that treat any nonzero status alike, or that retry on 255.
> Symptom: a remote command killed by a signal and an unreachable host are indistinguishable (both 255); a command that itself exits 255 looks like a transport failure.
> Fix: when the distinction matters, have the remote side print a sentinel (`; echo "rc=$?"`) on stdout or stderr and parse it, or run it under a wrapper that maps signals to 128+N.

> [!warning] Long commands
> Trigger: pasting a generated script into the command string.
> Symptom: above 262121 bytes ssh fails with "Connection reset by peer" (measured); on Linux servers above 131072 bytes `execve` may return `E2BIG` before the shell even starts.
> Fix: send the script on stdin to `sh -s`, or copy it with `sftp` and run it.

> [!warning] ForceCommand wrappers that re-evaluate the string
> Trigger: a `command=` or `ForceCommand` script that runs `eval "$SSH_ORIGINAL_COMMAND"` or `sh -c "$SSH_ORIGINAL_COMMAND"` after a prefix check.
> Symptom: the client controls the whole string, so `allowed-cmd; anything` or `allowed-cmd $(anything)` passes a prefix test and runs; measured here: `ssh host '$(id -un)'` arrived in `SSH_ORIGINAL_COMMAND` as that literal text, which would be executed by an `eval`.
> Fix: parse the string with a strict allowlist and execute a fixed argv without a shell, or use `internal-sftp` or a dedicated protocol instead of a shell string.

## Security and robustness

- Threat model: the remote command string is code.
  Whoever can influence a byte of it controls the remote account, with the privileges of the login shell.
  The same holds for the local side of `ProxyCommand`, `LocalCommand`, and `Match exec`.
- Treat quoting as an encoding for data, never as sanitizing: quote at the last moment, in one function, with a test that round-trips hostile strings (the lab's `roundtrip.sh` is that test).
- Prefer constant command strings.
  A command that never contains data cannot be injected; put data on stdin, in `SendEnv` or `SetEnv` variables the server accepts (see sshd_config(5) `AcceptEnv`), or in a file transferred first.
- Never build `ssh` options from untrusted strings: use `ssh -- "$host"`, validate hosts against `^[A-Za-z0-9._-]+$` and reject a leading `-`, and put the user in `-l` or `-o User=` rather than `user@host` in an untrusted string; OpenSSH 9.6 added some filtering, and the release note itself says it "is not guaranteed to be effective in all situations".
- Restrict what a key may do with `command=`, `restrict`, and `ForceCommand`, and treat `SSH_ORIGINAL_COMMAND` as hostile input as in the pitfall above.
- Bound every call: `-o BatchMode=yes -o ConnectTimeout=10`, `timeout` around the whole client, `ServerAliveInterval` for hangs, and `-n` or `</dev/null` wherever stdin is not meant to be forwarded.
- Check the exit status explicitly (`set -e` does not see a failed ssh inside a pipeline without `pipefail`), and decide how 255 maps to retries.
- Remote output is untrusted too: it can contain terminal escape sequences (see [[Terminal-Escape-Injection]], and [[ssh-agent-and-Forwarding]] for the agent-side risks).
- Secrets: a secret in the command string is visible in the remote `ps` output (the zsh `-c` line showed the full text above) and in `SSH_ORIGINAL_COMMAND`; send secrets on stdin or in a file with mode 0600.

## The principal's view

The decision is not how to quote but whether a shell string should be the interface at all.
A string interface means the caller and callee must agree on a grammar, on the callee's login shell, on rc-file behavior, and on every hop; the failures are silent splits, silent expansions, and injection.
Use `ssh host fixed-command` plus stdin whenever the remote side can read its input from stdin or a file; this removes the quoting problem and also the command-length limit.
Use `sq_quote` only for the residue (a path or an identifier passed as an operand), keep the function in one library with the hostile-string test, and write down that the remote account's shell must be POSIX or that the command is forced through `sh -s`.
Use a real tool when the shape is a fleet or a workflow: [[Fleet-Fan-Out-pssh-and-ansible-ad-hoc]] shows what those tools quote for you and where they still leave the problem to the module author.
Use SFTP (OpenSSH 9.0's choice for `scp` is the model) or a purpose-built agent with a typed API when the operation is "put a file" or "call a function"; the move away from shell strings in `scp` and the argument escaping that `rsync` added in 3.2.4 are the industry's verdict on the design.
The trade-off of the stdin approach is that the remote command cannot also use stdin interactively, needs `-T`, and makes the script harder to read in process listings; the trade-off of the string approach is that every call site is an injection review.
When the receiving host is not under your control, or the account shell is not POSIX, send the constant `sh -s` and a script, and accept the extra round trip of a here-document.

## Interview questions

> [!question] L5: What does `ssh host printf '%s\n' 'a b'` send to the server, and what does the remote command print?
>
> > [!success]- Answer
> > The client joins the operands after the host with single spaces, so the string is `printf %s\n a b`, with the local quotes gone.
> > The remote shell reads `%s\n` as the word `%sn` (an unquoted backslash only escapes the next character), so `printf` gets the format `%sn` and the arguments `a` and `b`.
> > The format is reused for each argument, so the output is `anbn` with no newline (checked with dash 0.5.13.5), and the quotes did not survive.
> > The right form is one string such as `ssh host "printf '%s\n' 'a b'"`, so the remote shell sees the quotes.
> >
> > Follow-up: How would you build the string if `a b` came from a variable that may contain a single quote?

> [!question] L5: Predict the output of `ssh host ./showargs.sh 'a b' ''`, given a `showargs.sh` that prints the argument count and each argument in angle brackets.
>
> > [!success]- Answer
> > The string is `./showargs.sh a b ` with a trailing space, because the empty operand adds only the separator.
> > The remote shell splits it into two arguments, so the output is `2 args: <a> <b>`.
> > The quoted space and the empty argument are both lost; lab tests 1 and 2 assert this model, and a real run confirmed that an empty operand vanishes.
> >
> > Follow-up: What local command line would deliver exactly two arguments, `a b` and the empty string?

> [!question] L5: Why does `while read h; do ssh "$h" uptime; done < hosts` process only the first host, and how do you fix it?
>
> > [!success]- Answer
> > `ssh` reads its own stdin to forward it to the remote command, and inside the loop that stdin is the `hosts` file, so the first `ssh` consumes the remaining lines.
> > Measured with a real client, the output was only `host=h1` for a three-host file.
> > Fix with `ssh -n "$h" uptime`, or `</dev/null`, or by reading the list on descriptor 3.
> >
> > Follow-up: Why does `ssh -n` break a remote command that reads from a pipe, and what do you use then?

> [!question] L6: Why does `ssh host "echo $HOME"` print the wrong directory, and how do you make a remote-side expansion explicit?
>
> > [!success]- Answer
> > Double quotes let the local shell expand `$HOME` before `ssh` runs, so the local home is pasted into the string.
> > Single quotes keep `$HOME` literal in the local parse, and the remote shell expands it in its own parse.
> > For a mix, quote the local pieces with `sq_quote` and leave the remote variables inside single quotes of the final string.
> >
> > Follow-up: What is the effect on a here-document, and how does `<<'EOF'` change it?

> [!question] L6: Write a POSIX function that quotes one word for a remote shell, and explain why it is correct.
>
> > [!success]- Answer
> > Wrap the word in single quotes and replace each embedded single quote by `'\''`: close the quote, add an escaped quote, reopen the quote.
> > It is correct because single quotes preserve every character literally except the single quote (POSIX.1-2024 XCU 2.2.2), and the escaped quote is the only character outside the quotes.
> > The empty string becomes `''`, which keeps empty arguments alive.
> > The lab's `sq_quote` does this with `case` and parameter expansion and no external process.
> >
> > Follow-up: Which login shells does this not protect, and what do you do for them?

> [!question] L6: Which three reasons other than quoting explain a command that works when typed into the remote shell but fails through `ssh host 'cmd'`?
>
> > [!success]- Answer
> > The `-c` shell is non-interactive and non-login, so it reads fewer startup files and has a different `PATH` (sshd's default is `/usr/bin:/bin:/usr/sbin:/sbin`).
> > No tty is allocated, so programs that check `isatty` behave differently.
> > The login shell may not be the shell you type into, and its rc files may print output or exit early.
> >
> > Follow-up: How do you find out which shell sshd uses for the account?

> [!question] L6: How do you pass a list of arbitrary file names to a remote command without any quoting?
>
> > [!success]- Answer
> > Send them on stdin NUL-delimited and let the remote `xargs -0` build the argv: `printf '%s\0' "$@" | ssh host 'xargs -0 cmd'`.
> > `xargs -0` is specified in POSIX.1-2024, and the remote command string is constant.
> > Limits: xargs may split the list into several runs, and the command cannot also use stdin.
> >
> > Follow-up: Which alternative works if the remote command must read stdin itself?

> [!question] L6: What does exit status 255 from `ssh` mean?
>
> > [!success]- Answer
> > It means an ssh error, per ssh(1), but the client also exits 255 when the remote process died from a signal, because `exit-signal` is not handled and `exit_status` stays -1.
> > A remote command that itself exits 255 is also indistinguishable.
> > Measured: `kill -9 $$` on the remote gave 255, as did a refused connection.
> >
> > Follow-up: Design a convention so a wrapper can tell the three cases apart.

> [!question] L7: How do you evaluate a `ForceCommand` script that runs `eval "$SSH_ORIGINAL_COMMAND"` after checking that the string starts with `backup `?
>
> > [!success]- Answer
> > It is injectable: the client controls the whole string, so `backup x; id` or `backup $(id)` passes the prefix check and runs.
> > `SSH_ORIGINAL_COMMAND` is the already-joined string, so there is no argv to trust.
> > Replace it with a strict parser that accepts a fixed grammar and runs a fixed argv with no shell, or give the account `internal-sftp` or a dedicated binary that reads a typed request on stdin.
> >
> > Follow-up: How would you also limit the damage if the parser has a bug (key options, user, and filesystem)?

> [!question] L7: Why can OpenSSH not make `ProxyCommand` safe against hostile host names in general, and what did 9.6 do?
>
> > [!success]- Answer
> > ssh_config(5) tokens such as `%h` are substituted into a string that is then run by a shell; the manual says they "are expanded without quoting or escaping of shell characters", and what is safe depends on the quoting the administrator wrote around the token.
> > ssh cannot know the context, so it cannot escape universally.
> > OpenSSH 9.6 bans most shell metacharacters in user and host names supplied on the command line (CVE-2023-51385, with git submodules as the example) and says the filter is not guaranteed to be effective in all situations.
> >
> > Follow-up: What do you change in a `ProxyCommand` line to make it safe regardless of the filter?

> [!question] L7: Argue for or against fixing the design: should the SSH protocol carry argv instead of a string?
>
> > [!success]- Answer
> > For: an argv would remove two parses and a class of injection, as `scp` moving to SFTP and `rsync` adding argument protection show.
> > Against: the string form is what makes `ssh host 'a | b && c'` possible, forced commands and shells need it, and RFC 4254 fixes it; a protocol extension would not reach existing servers.
> > A principal engineer designs around the protocol: constant commands, stdin for data, typed protocols for services, and a tested quoting library for the residue.
> >
> > Follow-up: Which parts of your fleet tooling would break if `exec` took an argv?

## Related

Prerequisites: [[SSH-Certificates]]

Next: [[Fleet-Fan-Out-pssh-and-ansible-ad-hoc]]

See also: [[SSH-Protocol-and-Keys]], [[SSH-Config-and-ProxyJump]], [[SSH-Multiplexing-ControlMaster]], [[ssh-agent-and-Forwarding]], [[Quoting-Backslash-Single-and-Double]], [[The-eval-Builtin]], [[Dollar-Single-Quotes]], [[Here-Documents]], [[Field-Splitting-and-IFS]], [[printf-versus-echo]]

## Further reading

- OpenSSH `ssh.c`, `session.c`, `clientloop.c`, V_10_6_P2: the join loop, the `SHELL -c` exec, and the exit-status handling, all read in this note.
- RFC 4254, section 6.5: the one-string `exec` request and the warning about spurious shell output.
- ssh(1), sshd(8), sshd_config(5), ssh_config(5) at man.openbsd.org: the command-argument sentence, `-n`, the exit status, `ForceCommand`, `RemoteCommand`, and the token warning.
- OpenSSH 9.0 release notes: why `scp` stopped needing double quoting.
- OpenSSH 9.6 release notes: the CVE-2023-51385 fix and its stated limits.
- POSIX.1-2024 XCU 2.2 (Quoting), sh `-c` and `-s`, xargs `-0`, and printf: the portable language the remote shell must speak.
- bash 5.3 `shell.c` and `config-top.h`: when a `-c` bash reads `.bashrc` under sshd.
- git `quote.c` and `connect.c`: a production quoting function and the option-injection guards after CVE-2017-1000117.
- rsync NEWS 3.2.4: backslash-escaping of arguments sent to the remote shell.
- NVD records for CVE-2017-1000117, CVE-2017-9800, CVE-2020-15778, and CVE-2023-51385: the incidents behind the pitfalls.
- Linux `binfmts.h` and execve(2): `MAX_ARG_STRLEN` and the argument-size limits that apply to `SHELL -c STRING`.
