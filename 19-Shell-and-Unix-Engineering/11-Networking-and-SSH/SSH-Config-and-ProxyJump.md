---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh_config.5"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/readconf.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/readconf.h"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh.1"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshconnect.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/channels.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd_config.5"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd.8"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/version.h"
  - "https://www.openssh.com/txt/release-5.4"
  - "https://www.openssh.com/txt/release-6.8"
  - "https://www.openssh.com/txt/release-7.3"
  - "https://www.openssh.com/txt/release-7.6"
  - "https://www.openssh.com/txt/release-8.4"
  - "https://www.openssh.com/txt/release-9.4"
  - "https://www.openssh.com/txt/release-9.6"
  - "https://www.openssh.com/txt/release-10.0"
  - "https://www.openssh.com/txt/release-10.1"
  - "https://www.rfc-editor.org/rfc/rfc4254.txt"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/exec.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2023-51385"
  - "https://nvd.nist.gov/vuln/detail/CVE-2025-61984"
  - "https://raw.githubusercontent.com/mkj/dropbear/master/manpages/dbclient.1"
  - "https://raw.githubusercontent.com/mkj/dropbear/master/CHANGES"
  - "https://raw.githubusercontent.com/libssh/libssh-mirror/master/src/config.c"
  - "https://raw.githubusercontent.com/libssh/libssh-mirror/master/include/libssh/libssh.h"
  - "https://the.earth.li/~sgtatham/putty/latest/htmldoc/Chapter4.html"
  - "https://the.earth.li/~sgtatham/putty/latest/htmldoc/Chapter7.html"
---

# SSH Config and ProxyJump

> [!summary] Claim
> `ssh` builds one option table by taking the first value it sees for each directive across `-o`, `~/.ssh/config` and `/etc/ssh/ssh_config`, and it compiles `ProxyJump` into an implicit `ProxyCommand` that runs another `ssh -W` per hop, so every hop re-reads that same configuration under its own name.

Part of [Networking and SSH from the Shell](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the client parses the config files line by line, a `Host` or `Match` line switches a per-file "active" flag, and an option is stored only if it is still unset; `ProxyJump a,b` becomes the string `ssh ... -W '[%h]:%p' b` (with `-J a` for the earlier hops) that is run as an ordinary `ProxyCommand`.
- Rule: order blocks from most specific to least specific with `Host *` last, put `ProxyJump none` on every jump host before any wildcard `ProxyJump`, and check the result with `ssh -G host` instead of reading the file.
- Trap: `Host` patterns match the name you typed (on the first pass), not the `Hostname` it maps to; the destination's settings and your `-o` options are not applied to jump hosts, which read their own stanzas.
- Portability: the syntax is OpenSSH's, not POSIX; `ProxyJump` and `Include` arrived in OpenSSH 7.3 (2016), `ProxyCommand` and `Match exec` are run by `$SHELL -c` with an `exec` prefix, so keep those strings POSIX-simple.
- When not to use it: a transport that is not SSH-to-sshd (an HTTP proxy, a vendor session broker) needs `ProxyCommand`; a fleet with thousands of hosts needs generated config or certificate-based access, not a hand-ordered file.

## Mental model

```mermaid
flowchart TD
  A["ssh -J / ProxyJump<br/>typed name: target"] --> B["process_config_files<br/>1 command line -o<br/>2 ~/.ssh/config<br/>3 /etc/ssh/ssh_config<br/>first value wins"]
  B --> C{"Match final or<br/>canonicalization?"}
  C -->|yes| D["second parse pass<br/>Host sees Hostname value"]
  C -->|no| E["fill_default_options"]
  D --> E
  E --> F{"jump_host set?"}
  F -->|no| G["direct TCP connect"]
  F -->|yes| H["implicit ProxyCommand<br/>ssh -l U -p P -J earlier-hops<br/>-F cfg -W 'host:port' last-hop"]
  H --> I["fork: user shell -c 'exec ...'<br/>two pipes become the transport"]
  I --> J["child ssh repeats this whole flow<br/>for the hop name"]
  J --> K["sshd on the hop opens a TCP<br/>connection to the next name"]
  I --> L["parent speaks SSH over the pipes<br/>end to end with the target sshd"]
```

The command line, the user file and the system file are read in that order into one option table in which the first writer wins (`B`).
A second pass over the same files happens only when `Match final` or hostname canonicalization asks for it (`C`, `D`), and it changes what `Host` and `Match` see.
If a jump host is configured (`F`), `ssh` does not open a socket itself: it turns the hop list into a command line (`H`) and runs it through `$SHELL -c` with its stdin and stdout connected to the parent by two pipes (`I`).
That child is a full `ssh` that resolves the hop name against the same files (`J`), authenticates to the hop, and asks the hop's `sshd` to forward a TCP stream onward (`K`).
The parent's own SSH protocol then runs over those pipes (`L`), which is why the hop sees only ciphertext of the inner session.

## How it works

### Sources and precedence

`ssh` takes configuration from the command line, then the user file `~/.ssh/config`, then the system file `/etc/ssh/ssh_config`, and "for each configuration directive, the first specified value will be used" (ssh_config(5), DESCRIPTION).
`ssh -F file` replaces both files, and `-F none` reads neither (openssh-portable master ssh.c, `process_config_files`: when `config != NULL` only that file is read, otherwise the user file and then `_PATH_HOST_CONFIG_FILE`).
`-o` options are fed to the same parser while the command line is still being scanned (ssh.c, `case 'o'` calls `process_config_line` with `activep == NULL`, which marks the line as a command-line directive), so they are always the first writer.
The initial state of every scalar option is a sentinel (`initialize_options` in readconf.c fills the structure with `-1` or `NULL`), and the setter for each keyword stores only when the sentinel is still there, for example `if (*activep && options->port == -1) options->port = value;` in the `oPort` case.
List-valued keywords such as `IdentityFile`, `CertificateFile`, `SendEnv` and `LocalForward` append instead, so for them "first" means "earliest in the list".

The user file is opened with `SSHCONF_CHECKPERM`, and `read_config_file_depth` then refuses it with `Bad owner or permissions on <file>` when the owner is neither root nor the calling uid or when `(st_mode & 022) != 0`.
A file named with `-F` skips that check, but every file pulled in by `Include` gets it (readconf.c, the `oInclude` case passes `flags | SSHCONF_CHECKPERM`).
The lab proves both halves: a `0666` included file aborts the run, a `0666` `-F` file is read.

### Line grammar

`process_config_line_depth` (readconf.c) strips trailing whitespace, lowercases the keyword, requires an argument, and splits the rest with `argv_split`, which understands double quotes and a `#` that starts a comment outside quotes.
A keyword and its value are separated by whitespace or exactly one `=` (ssh_config(5), DESCRIPTION), so `User=eq` and `user eq` are the same line, and keywords are case-insensitive while arguments are case-sensitive.
An unknown keyword is not skipped: the line is counted as bad, parsing continues to the end of the file, and `read_config_file_depth` then calls `fatal("%s: terminating, %d bad configuration options")`.
This happens even for a line inside a block that does not match the current host, because the keyword is parsed before the active flag is consulted; the lab asserts exit status 255 for both cases.
`IgnoreUnknown pattern-list` is the escape hatch for options that a newer or older client may not know.

### Host and Match

`Host` clears the active flag and then sets it if any pattern matches the host name `ssh` currently holds (readconf.c, the `oHost` case calls `match_pattern(host, arg)` for each argument).
A pattern is a string with `*` and `?` as the only wildcards, and `!pattern` negates: "If a negated entry is matched, then the Host entry is ignored, regardless of whether any other patterns on the line match" (ssh_config(5), `Host`).
In the code a matching negated pattern sets the flag to 0 and stops scanning the line, so `Host web* !web9` never applies to `web9`.
The comparison is case-sensitive, while the name printed by `ssh -G` is lowercased after the first pass (ssh.c calls `lowercase(host)` once it knows the argument is not an address), so `ssh WEB2` does not match `Host web*` yet connects to `web2`.

`Match` evaluates a conjunction of criteria in `match_cfg_line` (readconf.c).
The criteria in this release line are `all`, `canonical`, `final`, `exec`, `localnetwork`, `host`, `originalhost`, `tagged`, `command`, `user`, `localuser`, `version` and `sessiontype`, each negatable with `!` (ssh_config(5), `Match`).
Four details matter in practice:

- `Match host` compares against the name "after any substitution by the `Hostname` or `CanonicalizeHostname` options", while `originalhost` compares against what was typed (ssh_config(5)); the code expands `options->hostname` with the `%h` token before comparing.
- `Match user` compares against `options->user` as it stands at that line, falling back to the local login name, so an earlier `User` line in the file changes later `Match user` results (the lab sets `User by-original` first and then sees a `Match host ... user by-host` block that depends on it fail to match).
- `Match exec` runs its command through `execute_in_shell` under `$SHELL` once per parse pass, but only if every earlier criterion on the same line already matched; "skip execution if prior predicate failed" is a comment in the source and the lab proves the skip with a counter file.
- `Match final` makes the files be read a second time: "The `final` keyword requests that the configuration be re-parsed (regardless of whether `CanonicalizeHostname` is enabled), and matches only during this final pass" (ssh_config(5)).
  A plain `Match exec` therefore runs twice when a `Match final` line exists anywhere, and `ssh -G` runs `Match exec` commands too; the lab counts one execution, then two, then one for `Match final exec`.

### The second pass

After the first pass `ssh.c` substitutes the `Hostname` value (expanding `%h` against the typed name) into its file-scope `host` variable, optionally canonicalizes it, and, if `want_final_pass` is set or `CanonicalizeHostname` is not `no`, calls `process_config_files(options.host_arg, pw, 1, NULL)` again.
The second pass hands `Host` the substituted name, which is why a block `Host *.internal` does not match `ssh db` on the first pass but does match it on the second when `db` maps to `db01.internal`.
The lab shows this: with `Host db` setting `Hostname db01.internal` and a `Host *.internal` block that sets `User`, the user is the local login name until a `Match final all` line is added, after which the user comes from the `*.internal` block.
The rule to keep: `Host` sees the typed name on pass one and the `Hostname` value on pass two, `Match originalhost` always sees the typed name, and `Match host` sees the substituted name on both.

`CanonicalizeHostname yes` appends `CanonicalDomains` suffixes and consults DNS, but "for connections that do not use a `ProxyCommand` or `ProxyJump`" only; `always` extends it to proxied connections (ssh_config(5), `CanonicalizeHostname`).
The comment in ssh.c gives the reason: names "that will be interpreted by a proxy or jump host" must not be resolved locally unless the user asks.
Even when no lookup happens, the re-parse still runs: the lab sets `CanonicalizeFallbackLocal no`, which would make a direct connection to an unresolvable name fail, and shows that a proxied name still resolves to a configuration, still prints `hostname svc` unchanged, and still applies a `Match canonical` block.

### Include

`Include` accepts several paths, `glob(3)` wildcards, tokens, `${ENV}` expansion and a leading `~` for user files; "Wildcards will be expanded and processed in lexical order", and a relative path is relative to `~/.ssh` in a user file and to `/etc/ssh` in the system file (ssh_config(5), `Include`).
`readconf.c` runs `glob(arg2, GLOB_TILDE, ...)` and treats `GLOB_NOMATCH` as a debug message only, so an `Include` that matches nothing is silent (lab-proved).
The included lines are read with the current active flag: a file included from inside a non-matching `Host` block is read with `SSHCONF_NEVERMATCH` ("parse only"), so its `Host` lines cannot turn the block on, and its syntax is still checked.
A file reached through `Include` cannot override what an earlier line already set, because first-wins applies across files exactly as it does within one.
Recursion is bounded by `#define READCONF_MAX_DEPTH 16` and checked as `depth < 0 || depth > READCONF_MAX_DEPTH` in `read_config_file_depth`, which calls `fatal("Too many recursive configuration includes")`; the lab builds chains and finds that 16 levels of `Include` below the top file work and the 17th aborts, so a file that includes itself dies at the limit rather than looping.
A `~` in an include path of the system file is rejected with `bad include path`, because system configuration must not point into a user's home.

### Tokens and environment variables

`%h` is the remote host name, `%n` the name as typed, `%p` the port, `%r` the remote user, `%u` the local user, `%C` a hash of `%l %h %p %r %j`, and `%j` the `ProxyJump` value (ssh_config(5), TOKENS).
Which directives accept which tokens is fixed: `Hostname` accepts only `%%` and `%h`, `ProxyCommand` and `ProxyJump` accept `%%`, `%h`, `%n`, `%p` and `%r`, and `ControlPath`, `IdentityFile`, `Include`, `Match exec` and others accept the longer list.
The manual's warning is the security-relevant sentence: "Tokens are expanded without quoting or escaping of shell characters."
Environment variables are written `${VAR}` and are supported only by a short list of keywords (`CertificateFile`, `ControlPath`, `IdentityAgent`, `IdentityFile`, `Include`, `KnownHostsCommand`, `UserKnownHostsFile`), and a missing variable makes that setting be ignored with an error.
`ssh -G` prints the expanded `ControlPath` but leaves a `${LABKEY}` inside `IdentityFile` unexpanded, because that expansion happens when the file is opened, not when the table is dumped (observed here with OpenSSH 10.6p2).

### ProxyJump: parsing

`parse_jump` (readconf.c) is called from the `oProxyJump` case with `strict = cmdline`, and from `-J` with `strict = 1`.
It accepts `none`, which stores the literal host `none` only if no jump host is set yet, and otherwise a comma-separated list where each hop is `[user@]host[:port]` or an `ssh://` URI.
It walks the list backwards with `strrchr(sdup, ',')`: the first hop it parses is the last one in the string, the one adjacent to the target, and that hop becomes `jump_user`, `jump_host` and `jump_port`; everything before the last comma is kept verbatim in `jump_extra`.
The remaining hops are only syntax-checked.
`active &= o->proxy_command == NULL && o->jump_host == NULL` is what makes `ProxyCommand` and `ProxyJump` compete: "whichever is specified first will prevent later instances of the other from taking effect" (ssh_config(5), `ProxyJump`), and on success the function stores `proxy_command = "none"`.
The lab pins both orders with `ssh -G`, which prints either a `proxycommand` line or a `proxyjump` line, never both.
On the command line `-J` is parsed before any file, so it beats a `ProxyCommand` from a file, but `-o ProxyCommand=... -J ...` in that order fails with `Cannot specify -J with ProxyCommand`, and a second `-J` fails with `Only a single -J option is permitted (use commas to separate multiple jump hops)` (ssh.c, `case 'J'`).

Validation differs by origin.
From the command line (`strict`), each hop's host must pass `ssh_valid_hostname` (no leading `-`, no control characters, none of ``'`"$\;&<>|(){},`` and no whitespace) and the user must pass `ssh_valid_ruser`; the lab shows `-J 'a;b'` dying with `invalid hostname "a;b"` and `Invalid -J argument`.
That check on `-J` hops is new in OpenSSH 10.3 (release-10.3: "the -J and equivalent -oProxyJump=... options now validate user and host names ... passed via the command-line"); the 9.6 ban covered only the destination, so Alpine's OpenSSH 10.0p2 exits 0 and `ssh -G` prints `proxyjump a;b`.
Distributions backport the check, though: Debian's `1:10.0p1-7+deb13u3` lists it among "minor security fixes from 10.3p1" (Debian changelog), and the Debian 13 image refuses `-J 'a;b'` with the 10.3 messages while reporting `OpenSSH_10.0p2`, so below 10.3 the lab accepts either outcome, each asserted in full, and from 10.3 it requires the refusal.
From a config file the same text is accepted, on the stated assumption that whoever wrote the file knows what they are doing; the OpenSSH 9.6 release notes say user and host names from `ssh_config(5)` "are not subject to these restrictions" and the 10.1 notes relax usernames given as literals in a file in the same way (release-9.6, release-10.1).

`ssh -G` shows the result through `ssh_jump_spec`, which rebuilds `extra,user@host:port` and brackets numeric hosts, so `-J 'u@[::1]:2222,[fe80::1]'` round-trips unchanged (lab-proved).
The `none` marker is hidden: with `ProxyJump none` in effect `-G` prints no `proxyjump` line at all.

### ProxyJump: the implicit ProxyCommand

After the configuration is final, `main` in ssh.c turns the jump into a command string with this format (as of the 2026-11 master; the 10.6p2 client that the lab ran produces the same text):

```text
%s%s%s%s%s%s%s%s%s%s%.*s -W '[%%h]:%%p' %s
 ssh, " -l user", " -p port", " -J extra", " -F config", " -" + "vvv" truncated to debug_flag, jump_host
```

Concretely `ProxyJump alice@hop1:2200,hop2` becomes `ssh -J alice@hop1:2200 -F CONFIG -v -W '[%h]:%p' hop2`, the part before the last comma moves into a `-J`, and the nearest hop is the positional argument.
Only five things are propagated to that child: `-l`, `-p`, `-J` for earlier hops, `-F` when the parent used one, and the verbosity (`-v` up to `-vvv`).
Nothing else from the command line crosses over, which is why `ssh.1` says that configuration directives supplied on the command-line "generally apply to the destination host and not any specified jump hosts" (ssh.1, `-J`).
The same paragraph tells you to use `~/.ssh/config` for jump-host configuration.
The first word is `argv[0]` as given, and it falls back to the literal `ssh` found through `PATH` only when `argv[0]` contains a `/` but is not executable (`sshbin` logic in ssh.c: `if (strchr(argv0, '/') != NULL && access(argv0, X_OK) != 0) sshbin = "ssh";`), so a client started as `./ssh` runs its jump children as `./ssh`, and one started by a bare name runs them under that same name through `PATH`.
`options.proxy_use_fdpass = 0` is forced, because a jump must stream data rather than pass a descriptor.

Before building the string, `ssh` refuses a trivial loop: if the jump host equals the destination host, the ports are equal, and `strcmp(options.user, jumpuser) == 0` (with `jumpuser` defaulting to the destination user), it calls `fatal("jumphost loop via %s")`.
OpenSSH 8.4 added the username comparison ("also compare username when checking for JumpHost loops", bz#3057).
The check is local to one process, so a config whose hop differs only by user is not caught by the first `ssh`: `Host * / ProxyJump jumper@bastion` makes the parent spawn `ssh -l jumper ... bastion`, and the child, whose own user is now `jumper`, trips the check one level down (lab-reproduced with `-v`).

The string then goes through `ProxyCommand` machinery.
`ssh_proxy_connect` (sshconnect.c) creates two `pipe(2)` pairs, calls `expand_proxy_command`, and forks; the child `dup2`s the pipe ends onto descriptors 0 and 1, restores `SIGPIPE` to default, and runs `execv($SHELL, {shell, "-c", command_string, NULL})` with `$SHELL` falling back to `_PATH_BSHELL`.
`expand_proxy_command` prepends `exec ` and expands `%h %k %n %p %r`, so the shell that runs the string is replaced by the command and no shell lingers per hop (ssh_config(5), `ProxyCommand`: "executed using the user's shell `exec` directive to avoid a lingering shell process").
The parent then calls `ssh_packet_set_connection(ssh, pout[0], pin[1])`: from here on the SSH transport reads and writes the pipes as if they were a socket.
POSIX defines the pieces this relies on: `sh -c command_string` reads commands from the operand and "as if the string were the argument to the `system()` function", and `exec` replaces the shell with the command (POSIX.1-2024 XCU sh, `-c` and `command_string`; XCU exec).
The lab shows these steps with a recording `$SHELL`: the first argument is `-c`, the second begins `exec sh -c`, and with `SHELL=/bin/false` the proxy command never runs.

For `-J a,b` the process tree is therefore three clients for a two-hop chain: the outer `ssh` runs `ssh -J a -W target b`, which runs `ssh -W b a`, whose transport is a plain TCP connection to `a`.
The lab asserts the five debug lines in order (`Setting implicit ProxyCommand` and `Executing proxy command` for each level, and finally the neutralizing `exec sh -c 'exit 9'`), and the hop `-W '[hop2]:22'` shows that the inner command resolves `hop2` and its default port on its own.

### What -W asks of the hop

`ssh -W host:port` "requests that standard input and output on the client be forwarded to host on port over the secure channel" and implies `-N`, `-T`, `ExitOnForwardFailure` and `ClearAllForwardings` (ssh.1, `-W`); it was added in OpenSSH 5.4 as a "netcat mode" (release-5.4).
In the client, `channel_connect_stdio_fwd` (channels.c) creates a channel of type `stdio-forward` and calls `port_open_helper(ssh, c, "direct-tcpip")`, which sends the channel open of RFC 4254 section 7.2: `SSH_MSG_CHANNEL_OPEN` with type `direct-tcpip`, the host and port to connect, and the originator address and port (rfc4254 7.2).
So a jump hop is an ordinary local forward as far as the hop's `sshd` is concerned.
`AllowTcpForwarding` (`yes`, `all`, `local`, `remote`, `no`) and `PermitOpen` therefore decide whether the hop works, `DisableForwarding` overrides them all, and in `authorized_keys` the `restrict` option disables forwarding while `port-forwarding` re-enables it and `permitopen="host:port"` limits the destinations, with no pattern matching or name lookup (sshd_config(5); sshd(8) AUTHORIZED_KEYS FILE FORMAT).
The sshd_config manual adds the caveat that disabling TCP forwarding "does not improve security unless users are also denied shell access, as they can always install their own forwarders".

### Trust and host keys across hops

Each hop is its own SSH connection with its own host key check, run by the child that dials it against the same `known_hosts` files.
The target's host key is checked by the outermost `ssh`, which uses the name it was given: "Host key management will be done using the `Hostname` of the host being connected (defaulting to the name typed by the user)" and "`CheckHostIP` is not available for connections using a proxy command" (ssh_config(5), `ProxyCommand`).
`HostKeyAlias` replaces the name in the known-hosts lookup and is the tool for the case where several targets are reached through one forwarded address.
Because the target's SSH protocol runs inside the pipe, the hop can drop or reroute the stream but cannot read or alter it without failing the target's host key and MAC checks; this is the property that `ForwardAgent` on a bastion does not have.
`ssh.c` takes care of one more boundary: `set_identity_agent()` is called only after the connection (and so after any jump child has been started), with the comment that "the proxy (e.g. a ssh to a jump host) must not inherit the destination's agent".

### Seeing the result

`ssh -G host` runs the whole resolution, including `Match exec` side effects, `Hostname`, canonicalization and the jump-to-ProxyCommand step (so `jumphost loop via` is reported by it), and prints the table via `dump_client_config` instead of connecting (ssh.c, `if (config_test) { dump_client_config(...); exit(0); }` sits after the proxy construction).
`ssh -v` prints `Setting implicit ProxyCommand from ProxyJump: ...` and `Executing proxy command: ...`, and `-vvv` is passed to the children, so one command shows every level.
Use `-G` to answer "what will this host get", use `-v` to answer "what will actually run".

### Version history

| Feature | First release | Source |
|---|---|---|
| `ssh -W host:port` stdio forwarding | OpenSSH 5.4 | release-5.4 |
| `Match canonical`, negated `Match` criteria | OpenSSH 6.8 | release-6.8 |
| `ProxyJump` and `-J`, `Include` | OpenSSH 7.3 | release-7.3 |
| `Killed by signal 1` shown only at `LogLevel verbose`, so it stops appearing during `ssh -J` | OpenSSH 7.6 | release-7.6 |
| Username compared in jump-host loop check | OpenSSH 8.4 | release-8.4 |
| `Tag` and `Match tagged`, `Match localnetwork` | OpenSSH 9.4 | release-9.4 |
| Shell metacharacters banned in command-line user and host names | OpenSSH 9.6 | release-9.6 |
| `Match tagged ""` and `Match command ""` match the empty value | OpenSSH 10.0 | release-10.0 |
| Control characters banned in command-line and `%`-expanded user names | OpenSSH 10.1 | release-10.1 |
| User and host names of `-J` hops validated like the destination | OpenSSH 10.3 (backported by Debian in 10.0p1-7+deb13u3) | release-10.3; Debian changelog; lab: Alpine 10.0p2 accepts `-J 'a;b'`, Debian 10.0p2 refuses it |

## Numbers and limits

| Quantity | Value | Source or proof |
|---|---|---|
| Configuration sources and precedence | 3: command line, user file, system file | ssh_config(5) DESCRIPTION (master, 2026-11) |
| Include nesting limit | 16 levels (`READCONF_MAX_DEPTH`); 16 levels below the top file work, the 17th aborts | readconf.c; lab test on OpenSSH_10.6p2, macOS arm64 |
| Jump options per command line | 1 `-J` option, any number of comma-separated hops | ssh.c `case 'J'`; lab |
| `ssh` client processes for N hops | N + 1 (3 for two hops, one parent and two children) | lab: five debug lines for two hops |
| TCP connections for N hops | N + 1: client to hop 1, hop i to hop i + 1, last hop to target | mechanism (`-W` is a `direct-tcpip` forward per hop) |
| Verbosity propagated to hop children | `-v` up to `-vvv` (maximum 3) | ssh.1 `-v`; ssh.c format string |
| Exit status of `ssh` on its own error | 255 | lab: every `ssh` failure asserted as 255 |
| `%C` length | 40 hex characters (SHA-1) and it changes when the jump list changes | lab, OpenSSH_10.6p2 |
| Permission bits that reject an included file | any of `022` set, or owner not root and not the caller | readconf.c `read_config_file_depth` |
| `ServerAliveCountMax` default | 3; with `ServerAliveInterval 15`, about 45 s to give up | ssh_config(5) |
| `ServerAliveInterval` default | 0 (no probes) | ssh_config(5) |
| `ConnectionAttempts` default | 1, one try per second | ssh_config(5) |
| `ConnectTimeout` scope | covers TCP connect and the initial protocol handshake and key exchange | ssh_config(5); sshconnect.c `timeout_ms` |
| Default port | the `ssh` service from `getservbyname`, else the compiled default; the lab observes 22 | readconf.c `default_ssh_port`; lab |

All "lab" figures were produced here on 2026-11-28 with OpenSSH_10.6p2 (Homebrew, macOS arm64); source citations are to the openssh-portable master files fetched the same day (readconf.c 1.425 of 2026/11/26, ssh_config.5 1.436 of 2026/11/26, sshconnect.c 1.396 of 2026/11/28), so a release older than the master may differ.
(as of 2026-11)

## Portability

| Environment | Behavior that matters here | Evidence |
|---|---|---|
| POSIX sh | `ProxyCommand`, `Match exec` and `LocalCommand` are run as `$SHELL -c 'exec ...'`; POSIX specifies `sh -c` and `exec` | POSIX.1-2024 XCU sh `-c`, XCU exec; sshconnect.c `ssh_proxy_connect` |
| macOS bash 3.2 (`/bin/sh`) | the lab and probe ran here (bats default `sh`); all 34 tests passed on 2026-11-29 (one run, OpenSSH_10.6p2) | lab run on this Mac |
| current bash, zsh native, zsh `--emulate sh`, dash, ksh93, mksh, yash, posh, BusyBox ash | the probe script is plain `sh`, and one lab test asserts the same `get` output under every family via `lab_shell_family`; all 34 tests passed under every shell of the Alpine 3.22 and Debian 13 images once the probe expanded its optional arguments as `${1+"$@"}`, because posh under `set -u` aborts on a bare `"$@"` with no arguments (`@: parameter not set`) | shell matrix, 2026-12-05 |
| login shell that is not Bourne-like (fish, csh family) | the proxy command string is handed to `$SHELL -c`, so a `ProxyCommand` that uses POSIX redirections can fail to parse | mechanism from `ssh_proxy_connect`; the lab proves only that `$SHELL` is what runs it |
| Apple `/usr/bin/ssh` | OpenSSH_10.5p1 on this Mac accepts `-J` and prints `proxyjump a` for `-G` | measured here |
| Homebrew `ssh` | OpenSSH_10.6p2; every lab test passed against it | lab run |
| OpenSSH before 7.3 | no `ProxyJump`, no `-J`, no `Include` | release-7.3 |
| OpenSSH before 9.6 | no command-line metacharacter check; the lab test for it assumes 9.6 or later | release-9.6 |
| GNU, BSD, macOS, BusyBox and uutils userland | the probe uses only `awk -v` with `sub`, `grep -v`, `sed -n -e`, `tr -d`, `wc -l`; none depends on a GNU extension | by construction; not run on a BusyBox or uutils userland here |
| Dropbear `dbclient` | no `ProxyJump`: `-J` means a proxy command, run as `exec proxy_command` by the default shell, and `-o ProxyCommand` is accepted; the optional `~/.ssh/dropbear_config` reads "a very limited subset" of `ssh_config(5)` keywords, no advanced features, and is not read for multi-hop connections | dropbear `manpages/dbclient.1` (`-J`, FILES); dropbear `CHANGES` (config file disabled by default when it was added) |
| PuTTY `plink` | no `ssh_config` and no `ProxyJump`: `-proxycmd command` uses a local proxy command, and an SSH proxy is a PuTTY saved session named in the Proxy hostname field, which allows multi-hop paths | PuTTY manual chapters 4 (proxy settings) and 7 (plink options) |
| libssh clients | the library has its own config parser with `Include` (depth-limited) and a `ProxyJump` keyword, plus `SSH_OPTIONS_PROXYJUMP`; the supported keyword set is its own subset, so check it per release instead of assuming OpenSSH semantics | libssh `src/config.c`, `include/libssh/libssh.h` (master, as of 2026-11) |

`%j` is the one place where the source and a shipped client disagree in this session.
The master `ssh_jump_spec` comment promises "all hops, including any user and port", but on OpenSSH_10.6p2 `-o 'ControlPath=/x/%j'` for `ProxyJump ops@jump.example:2200` printed `/x/jump.example`, so do not rely on `%j` carrying the user or port across releases.

## Worked example

The lab is [lab](../labs/11-ssh-config-and-proxyjump/).
Its probe `sshcfg.sh` is shown here byte for byte; it never touches the network because every mode runs `ssh -G` or an `ssh -v` whose chain ends in a `ProxyCommand` that exits at once.

```sh
#!/bin/sh
# Probes for ssh_config resolution. Nothing here touches the network:
# every mode runs `ssh -G` (print the resolved configuration) or an `ssh -v`
# whose proxy chain ends in a ProxyCommand that exits at once.
#
#   sshcfg.sh get CONFIG KEY HOST [SSH_ARG...]   value(s) of KEY in the `ssh -G` output, or <unset>
#   sshcfg.sh err CONFIG HOST [SSH_ARG...]       stderr of `ssh -G`, same exit status
#   sshcfg.sh run CONFIG HOST [SSH_ARG...]       stderr of a real (failing) connect, same exit status
#   sshcfg.sh implicit CONFIG HOST               the proxy command lines `ssh -v` reports
set -u
# The optional SSH_ARG list is expanded as ${1+"$@"}: under set -u, posh aborts on a bare "$@"
# when there are no positional parameters ("@: parameter not set").

# strip_cr TEXT: print TEXT without carriage returns (ssh ends its fatal and debug lines with CR LF).
strip_cr() {
  tr -d '\r' <<EOF
$1
EOF
}

mode=${1:-}
[ "$#" -ge 3 ] || {
  printf 'usage: sshcfg.sh get|err|run|implicit CONFIG ...\n' >&2
  exit 2
}
shift
config=$1
shift

case $mode in
  get)
    [ "$#" -ge 2 ] || exit 2
    key=$1
    shift
    host=$1
    shift
    out=$(ssh -G -F "$config" ${1+"$@"} "$host" 2>/dev/null) || exit "$?"
    printf '%s\n' "$out" | awk -v k="$key" '
    $1 == k { sub(/^[^ ]+ ?/, ""); print; found = 1 }
    END { if (!found) print "<unset>" }'
    ;;
  err)
    host=$1
    shift
    err=$(ssh -G -F "$config" ${1+"$@"} "$host" 2>&1 >/dev/null)
    rc=$?
    clean=$(strip_cr "$err")
    printf '%s\n' "$clean" | grep -v '^Pseudo-terminal'
    exit "$rc"
    ;;
  run)
    host=$1
    shift
    err=$(ssh -F "$config" -o BatchMode=yes -o ConnectTimeout=10 ${1+"$@"} "$host" true 2>&1 </dev/null)
    rc=$?
    clean=$(strip_cr "$err")
    printf '%s\n' "$clean"
    exit "$rc"
    ;;
  implicit)
    host=$1
    err=$(ssh -v -F "$config" -o BatchMode=yes -o ConnectTimeout=10 "$host" true 2>&1 </dev/null)
    clean=$(strip_cr "$err")
    printf '%s\n' "$clean" | sed -n -e 's/^debug1: \(Setting implicit ProxyCommand.*\)$/\1/p' -e 's/^debug1: \(Executing proxy command.*\)$/\1/p'
    ;;
  *)
    printf 'sshcfg.sh: unknown mode %s\n' "$mode" >&2
    exit 2
    ;;
esac
```

A two-hop configuration whose jump hosts are neutralized so that nothing leaves the machine (this is the configuration of the lab test "the jump list is stored last hop first"):

```text
Host hop1 hop2
  ProxyCommand sh -c 'exit 9'
Host target
  Hostname target.invalid
  Port 2022
  ProxyJump alice@hop1:2200,hop2
Host *
  User carol
```

Output captured on 2026-11-28 with OpenSSH_10.6p2 on macOS arm64, with the config saved as `cfg`:

```text
$ sshcfg.sh get cfg proxyjump target
alice@hop1:2200,hop2
$ sshcfg.sh get cfg user target
carol
$ sshcfg.sh implicit cfg target
Setting implicit ProxyCommand from ProxyJump: ssh -J alice@hop1:2200 -F cfg -v -W '[%h]:%p' hop2
Executing proxy command: exec ssh -J alice@hop1:2200 -F cfg -v -W '[target.invalid]:2022' hop2
Setting implicit ProxyCommand from ProxyJump: ssh -l alice -p 2200 -F cfg -v -W '[%h]:%p' hop1
Executing proxy command: exec ssh -l alice -p 2200 -F cfg -v -W '[hop2]:22' hop1
Executing proxy command: exec sh -c 'exit 9'
```

Read it top to bottom.
The first pair is the process the user started: it keeps the nearest hop `hop2` as the positional argument, moves `alice@hop1:2200` into `-J`, and expands `%h` and `%p` to the target's name and port.
The second pair is the child's own `ProxyJump`-to-`ProxyCommand` step for `hop2`, which now has one hop left (`-l alice -p 2200 ... hop1`) and a target port of 22 because `hop2` has no `Port`.
The last line is `hop1`'s stanza, found by the same lookup in the same file, which is the proof that jump hosts read their own configuration.
Note that `User carol` from `Host *` is not on the command lines of the children, which use `-l alice` for `hop1` and nothing for `hop2`.
The `hop2` child still ends up as `carol`, but only because it reads `Host *` itself under its own name (`sshcfg.sh get cfg user hop2` prints `carol` on OpenSSH_10.6p2), while for `hop1` the `-l alice` on its command line is the first writer and wins.

The loop case, from the lab test "a Host * ProxyJump that also matches the jump host is a loop":

```text
Host *
  ProxyJump bastion
Host bastion
  ProxyJump none
```

```text
$ sshcfg.sh run bad bastion
jumphost loop via bastion
rc=255
```

`Host *` is first, so its `ProxyJump` is the first value and the later `ProxyJump none` loses.
Swapping the two blocks makes `sshcfg.sh get cfg proxyjump bastion` print `<unset>`, which the lab asserts next to the failing order.

The bats file `ssh-config.bats` has 34 tests, all of which passed on the run that produced this output.
This is a simplified excerpt of one of them:

```bash
@test "first value wins: specific blocks before Host * decide, a negated pattern drops the whole block" {
  printf '%s\n' \
    'Host web1' '  User alice' \
    'Host web* !web9' '  User bob' '  Port 2200' \
    'Host *' '  User carol' '  Port 22' >"$T/c"
  get "$T/c" user web2
  [ "$output" = bob ]
  get "$T/c" user web9
  [ "$output" = carol ]
}
```

## Pitfalls

> [!warning] Wildcard ProxyJump that also matches the jump host
> Trigger: `Host *` (or `Host *.example.com`) with `ProxyJump bastion`, placed before the stanza for `bastion`.
> Symptom: `jumphost loop via bastion` (status 255), or, when the jump entry carries a different user than the stanza resolves to, one more level of children before the same message.
> Fix: put `Host bastion` with `ProxyJump none` first, or exclude it with `Host * !bastion`; confirm with `ssh -G bastion | grep -i proxyjump` which must print nothing.
> Source: ssh.c "jumphost loop"; the username comparison was added in OpenSSH 8.4 (release-8.4, bz#3057); the lab test "a Host * ProxyJump that also matches the jump host is a loop".

> [!warning] General block above specific block
> Trigger: `Host *` with `User` or `IdentityFile` before `Host prod-*`.
> Symptom: the specific block's `User` is silently ignored, because the first obtained value is used; list-valued options still accumulate, so a `Host *` `IdentityFile` is offered before the specific one, and an agent that holds many keys offers all of them unless `IdentitiesOnly` is set.
> Fix: most specific first, `Host *` last, and add `IdentitiesOnly yes` where an agent holds many keys, which is the situation that option is intended for (ssh_config(5), `IdentitiesOnly`).

> [!warning] Host matches the typed name, not the Hostname
> Trigger: `Host db` with `Hostname db01.internal`, plus `Host *.internal` carrying the settings you want.
> Symptom: `ssh db` does not get them, `ssh db01.internal` does, and adding an unrelated `Match final` line changes the answer because the second pass matches the substituted name.
> Fix: use `Match host *.internal` for "after Hostname" and `Match originalhost` for "as typed", and verify with `ssh -G`; the lab proves each case.

> [!warning] Pattern case and the printed hostname
> Trigger: `ssh WEB2` against `Host web*`.
> Symptom: the block does not apply (patterns are case-sensitive) although `ssh -G` reports `hostname web2` (lowercased).
> Fix: write the host in the case used in the file, or put a `Host [Ww][Ee][Bb]*` alternative; do not assume DNS case-insensitivity carries over.

> [!warning] Settings for the destination are not applied to the jump
> Trigger: `ssh -o StrictHostKeyChecking=no -o IdentityFile=k -J bastion target` or a `Host target` block with `IdentityFile`.
> Symptom: the bastion prompts for a host key or offers the wrong key, since only `-l`, `-p`, `-J`, `-F` and `-v` are passed to the hop (ssh.c) and the destination's stanza does not apply to the hop (ssh.1, `-J`; ssh_config(5), `ProxyJump`).
> Fix: give the bastion its own `Host bastion` stanza with `User`, `IdentityFile` and `IdentitiesOnly`; the lab test "a single jump host becomes ssh -l USER -p PORT -W" shows the hop picking up its own stanza.

> [!warning] Unknown directive in a block that does not match
> Trigger: a new keyword (or a typo) anywhere in the file, for example `Tag` under an OpenSSH older than 9.4.
> Symptom: `Bad configuration option` and exit status 255 for every host, including ones the block never matched, because the file is parsed in full.
> Fix: spell the directive right, or declare `IgnoreUnknown` ahead of the first use when one file serves clients of different ages (lab tests "an unknown directive aborts" and "a bad directive aborts the run even inside a block that does not match").

> [!warning] `Match exec` has side effects and runs more than once
> Trigger: `Match exec "some-script %h"` in a file also read by `ssh -G`, `scp` or `git`, or alongside `Match final`.
> Symptom: the command runs once per parse pass even for `ssh -G`, so a counter, a lock or a VPN check fires twice; and the shell is `$SHELL`, which may not be POSIX.
> Fix: keep the command idempotent and fast, put `Match final exec` where it should run once, and note the manual's warning not to use `exec` in `/etc/ssh/ssh_config` for security-sensitive settings (ssh_config(5), `Match`); lab tests "Match exec runs once per parse pass" and "Match exec is skipped when an earlier criterion on the line already failed".

> [!warning] Token injection through ProxyCommand and LocalCommand
> Trigger: `ProxyCommand sh -c "nc %h %p"` or `Match exec "check %u"` with a host or user that comes from an untrusted source such as a git submodule URL.
> Symptom: tokens are inserted "without quoting or escaping of shell characters" (ssh_config(5), TOKENS), so a name containing `;` or `$(...)` executes; OpenSSH 9.6 added a ban on most shell metacharacters in command-line user and host names because a git submodule could carry such names, and 10.1 banned control characters in user names (release-9.6, release-10.1).
> Fix: upgrade, never build `ssh` command lines from untrusted strings, quote tokens in the config, and prefer `ProxyJump`, which has no shell step for user data beyond the validated names; the lab test "hostnames from the command line are validated" shows the command-line check and the config exemption.
> CVE identifiers: the 9.6 fix is CVE-2023-51385 ("In ssh in OpenSSH before 9.6, OS command injection might occur if a user name or host name has shell metacharacters", NVD), and the 10.1 control-character fix is CVE-2025-61984 (NVD).

> [!warning] ProxyCommand under a non-POSIX login shell
> Trigger: `SHELL=/usr/bin/fish` or a csh-family shell with a `ProxyCommand` that uses `2>/dev/null` or `$(...)`.
> Symptom: a parse error from the shell, or the proxy command never running and `ssh` reporting `Connection closed by UNKNOWN port 65535`.
> Fix: keep proxy commands to `exec`-friendly simple words, or wrap them as `sh -c '...'` (the lab test "ProxyCommand runs as exec under $SHELL -c" shows the `-c` and `exec ` prefix, and "a SHELL that cannot exec" shows that an unusable `$SHELL` means the command does not run).

> [!warning] Timeouts and keepalives belong in Host *
> Trigger: a bastion path through a NAT or firewall that drops idle flows, with `ServerAliveInterval` set only in the destination's block.
> Symptom: the outer session dies silently while the hop sessions never probe; the children read the file under their own names, so a destination-only stanza does not reach them.
> Fix: set `ServerAliveInterval` and `ServerAliveCountMax` in `Host *` so every hop's `ssh -W` inherits them; the manual's own arithmetic is 15 s times 3 probes, about 45 s to detect a dead peer (ssh_config(5), `ServerAliveCountMax`).
> Status: mechanism from sshconnect.c and ssh.c, not a lab test.

> [!warning] Include path and permission surprises
> Trigger: `Include conf.d/*` in `/etc/ssh/ssh_config` expecting `~/.ssh` as the base, a `~` path in the system file, or an included file left at `0666`.
> Symptom: relative paths resolve under `/etc/ssh` for the system file and `~/.ssh` for user files; `bad include path`; `Bad owner or permissions on <file>`.
> Fix: use absolute paths in tooling, keep included files at `0644` or `0600`, and remember that a glob that matches nothing is silent (lab tests for parse-only `Include`, empty globs and file permissions).

## Security and robustness

- Prefer `ProxyJump` over `ForwardAgent` for reaching hosts behind a bastion: with `ProxyJump` the private key operation happens on the client and the bastion handles only ciphertext, whereas `ForwardAgent yes` lets anyone with control of the bastion's account or root use the agent while the session lasts (the agent socket details belong to [[ssh-agent-and-Forwarding]]).
- Lock the hop down on the server side: `AllowTcpForwarding local` is enough for `direct-tcpip`, `PermitOpen` can restrict the reachable `host:port` pairs, and in `authorized_keys` use `restrict,port-forwarding,permitopen="host:22"` for a jump-only key (sshd_config(5), sshd(8)); a bastion that denies shell and forwarding is a bastion that cannot be used.
- The config files themselves are trust boundaries.
  The user file and every `Include`d file must not be group or world writable (readconf.c), and `Match exec`, `ProxyCommand` and `LocalCommand` run arbitrary commands, so a writable config is code execution on the next `ssh`.
- Treat untrusted host and user strings as hostile input: validate before `ssh`, put `--` or an `ssh://` URI form behind a check for a leading `-`, and note that `ssh_valid_hostname` rejects names starting with `-`, but it is applied to command-line names and `-J` hops, not to a `Hostname` written in a file.
- Host key hygiene: with a proxy, `CheckHostIP` does not work and the name in `known_hosts` is the typed or `Hostname` name, so use `HostKeyAlias` when many targets share an address, and avoid `StrictHostKeyChecking no` on `Host *`, which would also apply to every jump hop through the same stanza.
- Robustness: set `ConnectTimeout` (it covers the chain's handshake), add `ServerAliveInterval` to `Host *`, and keep `BatchMode yes` in scripts so a missing key fails fast instead of prompting inside a pipe.
- Never put credentials in a config file that is committed; `IdentityFile` paths and `IdentityAgent` sockets are fine, key material is not.
- Detection: `ssh -G host` before a change, `ssh -vvv` after, and grep for `Setting implicit ProxyCommand` to audit what a jump will really execute.
  Certificate and host-key trust for the hops is covered in [[SSH-Certificates]] and [[SSH-Protocol-and-Keys]]; remote command quoting in [[SSH-Remote-Command-Quoting]].

## The principal's view

A principal does not edit `~/.ssh/config` per laptop; they decide what the contract is.
The decision is usually: bastion access is expressed once, as a small generated `Include` file per environment (`Host *.prod ProxyJump ops@bastion.prod`, `Host bastion.prod ProxyJump none`), reviewed like code, and a lint step runs `ssh -G` for a handful of canonical hosts and asserts `proxyjump`, `user` and `identityfile` against expected values.
That turns first-value-wins and typed-name matching from folklore into a regression test, which is exactly what the lab here does in miniature.

The trade-offs, named plainly:

- Every hop is one more full SSH handshake and one more process; latency grows with the number of hops, and a `ControlMaster` on the first hop amortizes it ([[SSH-Multiplexing-ControlMaster]]), with the `%C` hash keyed on the jump list so different routes do not share a socket.
- A config that relies on ordering is fragile, so generate it, do not hand-edit it, and keep wildcard `ProxyJump` rules narrow enough that the bastion itself can never match them.
- `Match exec` is a back door to arbitrary logic; one or two uses (network detection) are defensible, ten are a build system hiding in a config file.
- Do not use `ProxyJump` when the transport is not "SSH to an sshd that allows forwarding": an HTTP proxy, a vendor session broker or a zero-trust connector needs `ProxyCommand` with the vendor's helper, and a fleet that needs per-session authorization and audit needs short-lived certificates ([[SSH-Certificates]]) and a command-recording bastion, not a longer config.
- Above two hops, ask why: the usual answer is a network design that should be fixed, not a longer `ProxyJump`.
- For ad-hoc fleet commands, fan out with [[Fleet-Fan-Out-pssh-and-ansible-ad-hoc]] and let each tool's `ssh` read the same config, so the routing logic exists in one place.

## Interview questions

> [!question] L5: What does `ssh -J bastion target` actually run?
>
> > [!success]- Answer
> > `ssh` parses `-J` with `parse_jump`, stores `bastion` as the jump host, and builds a `ProxyCommand` string.
> > That string is `ssh -W '[%h]:%p' bastion` (plus `-l`, `-p`, `-F` and `-v` when they apply), which runs as `$SHELL -c 'exec ...'` with two pipes as its stdin and stdout.
> > The parent speaks the SSH protocol to `target` over those pipes, and `sshd` on `bastion` opens a TCP connection to `target`.
> >
> > Follow-up: how many `ssh` processes run on the client for `-J a,b`, and why?

> [!question] L5: Why is the `User` from my specific `Host` block ignored?
>
> > [!success]- Answer
> > For each directive the first obtained value is used, so an earlier `Host *` block that sets `User` wins over a later specific block.
> > The fix is to order blocks from most specific to least specific and to confirm with `ssh -G host`.
> > List-valued options such as `IdentityFile` accumulate instead of being replaced.
> >
> > Follow-up: which options accumulate, and what is the symptom on a server with a low `MaxAuthTries`?

> [!question] L5: Predict the output
> Given this file `q`, what do `ssh -G -F q a`, `ssh -G -F q b` and `ssh -G -F q c` print for `user` and `port`?
>
> ```text
> Host a b
>   User x
> Host b
>   User y
>   Port 2
> Host *
>   Port 3
> ```
>
> > [!success]- Answer
> > `a` gets user `x` and port `3`, `b` gets user `x` and port `2`, and `c` gets the local login name and port `3`.
> > For `b` the first block sets `User x`, the second block's `User y` loses, the second block sets `Port 2` before `Host *` can.
> > This was run against OpenSSH 10.6p2 and printed `a: user x port 3`, `b: user x port 2`.
> >
> > Follow-up: what changes if the `Host *` block is moved to the top?

> [!question] L6: Debug this configuration
> Every `ssh` command fails with `jumphost loop via bastion.example.com`.
>
> ```text
> Host *
>   ProxyJump bastion.example.com
> Host bastion.example.com
>   User ops
> ```
>
> > [!success]- Answer
> > `Host *` matches the bastion itself, so the destination equals the jump host with the same port and user, and `ssh.c` refuses it.
> > Because first value wins, the wildcard has to come after a block that says `ProxyJump none` for the bastion.
> > The fix is a first block `Host bastion.example.com` with `User ops` and `ProxyJump none`, then `Host *` with the jump.
> > Verify with `ssh -G bastion.example.com | grep proxyjump`, which must print nothing.
> >
> > Follow-up: what happens, and at which process level is it caught, if the jump is written `jumper@bastion.example.com`?

> [!question] L6: Why does `Host *.internal` not apply to `ssh db` when `Host db` sets `Hostname db01.internal`?
>
> > [!success]- Answer
> > On the first parse pass `Host` patterns are matched against the typed name, `db`, not against the `Hostname` value.
> > A `Match host *.internal` block does match, because `Match host` compares against the name after `Hostname` substitution.
> > If a second pass happens (a `Match final` line or `CanonicalizeHostname`), `Host *.internal` is evaluated again against `db01.internal` and now matches, which makes the result depend on unrelated lines.
> >
> > Follow-up: how do you write a rule that means "as typed" and one that means "after substitution"?

> [!question] L6: A `Match exec` counter file shows two executions per `ssh -G`. Why?
>
> > [!success]- Answer
> > `Match exec` runs once per configuration parse pass, and `ssh -G` still runs the full resolution.
> > Any `Match final` line (or enabled canonicalization) triggers a second pass, so a plain `Match exec` earlier in the file runs again.
> > A `Match final exec` runs only on the final pass, and an `exec` after a criterion that already failed is skipped.
> >
> > Follow-up: how would you make a VPN-detection `exec` run exactly once?

> [!question] L6: Why does `-o StrictHostKeyChecking=no` not stop the bastion's host key prompt?
>
> > [!success]- Answer
> > Command-line options apply to the destination, not to jump hosts; only `-l`, `-p`, `-J`, `-F` and `-v` are passed to the child that dials the hop.
> > The hop reads its own stanza from the configuration file, so settings for it belong in a `Host bastion` block.
> > Disabling host key checking is itself unsafe and should be replaced by a pinned `known_hosts` entry for the bastion.
> >
> > Follow-up: how would you pass a different config file to every hop and the target at once?

> [!question] L7: Why prefer `ProxyJump` to `ForwardAgent` for reaching hosts behind a bastion, and what must the bastion allow?
>
> > [!success]- Answer
> > With `ProxyJump` the target's SSH session runs end to end inside a `direct-tcpip` channel, so the bastion sees ciphertext and never gets a way to use the client's agent.
> > `ForwardAgent` exposes an agent socket to anyone who can read it on the bastion for the life of the session.
> > The bastion must allow TCP forwarding for the user (`AllowTcpForwarding yes` or `local`, not `DisableForwarding yes`) and, if `PermitOpen` is set, the target's `host:port`.
> >
> > Follow-up: write the `authorized_keys` options for a key that may only be used to jump to `app1:22`.

> [!question] L7: A fleet of 5000 hosts across three networks needs bastion access. What do you ship?
>
> > [!success]- Answer
> > A generated `Include`d config per environment with narrow `Host` patterns, `ProxyJump none` on the bastions before the wildcard, and a CI check that resolves a sample of hosts with `ssh -G` and compares `proxyjump`, `user` and `identityfile`.
> > Authentication moves to short-lived certificates so that there is no key distribution to bastions, and the bastions allow forwarding only to the destinations they front.
> > `ServerAliveInterval` and `ConnectTimeout` live in `Host *`, a `ControlMaster` on the first hop keeps latency flat, and `Match exec` is limited to one network-detection rule.
> > The trade-off is that the generator and its tests become the product, and a wrong ordering rule fails open to the wrong hop rather than closed.
> >
> > Follow-up: how do you stop a developer's personal wildcard from shadowing the managed file?

> [!question] L7+: How does a hostile host or user name reach a shell through `ssh_config`, and what did OpenSSH change?
>
> > [!success]- Answer
> > Tokens such as `%h` and `%u` in `ProxyCommand`, `LocalCommand` and `Match exec` are substituted "without quoting or escaping of shell characters", so a name like `a;cmd` executes if it lands unquoted in a command line.
> > The git submodule case made this reachable from untrusted data (CVE-2023-51385), and OpenSSH 9.6 began to reject most shell metacharacters in command-line user and host names, with 10.1 adding control characters in user names.
> > Names that come from the configuration file are exempt, so the real defence is to quote tokens and to never build `ssh` command lines from untrusted strings.
> > The check is not a guarantee, as the 9.6 notes themselves say.
> >
> > Follow-up: what does `ssh_valid_hostname` reject, and what does it deliberately allow?

## Related

Prerequisites: [[ssh-agent-and-Forwarding]]

Next: [[SSH-Multiplexing-ControlMaster]]

See also: [[SSH-In-Depth-Keys-Forwarding-Certificates-and-FIDO2]], [[Harden-SSH-Access-With-Certificates-and-Hardware-Keys]], [[SSH-Protocol-and-Keys]], [[SSH-Port-Forwarding-and-Tunnels]], [[SSH-Certificates]], [[SSH-Remote-Command-Quoting]]

## Further reading

- ssh_config(5), https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh_config.5 - the normative text for `Host`, `Match`, `Include`, `ProxyJump`, `ProxyCommand`, patterns and tokens.
- readconf.c, https://raw.githubusercontent.com/openssh/openssh-portable/master/readconf.c - `match_cfg_line`, `process_config_line_depth`, `read_config_file_depth`, `parse_jump` and `ssh_jump_spec` are the whole parser.
- ssh.c, https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh.c - `process_config_files`, the second parse pass, and the code that turns a jump into a `ProxyCommand`.
- sshconnect.c, https://raw.githubusercontent.com/openssh/openssh-portable/master/sshconnect.c - `ssh_proxy_connect` and `expand_proxy_command`, which show exactly how the proxy string is run.
- ssh(1), https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh.1 - `-G`, `-J` and `-W` as documented.
- sshd_config(5) and sshd(8), https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd_config.5 - `AllowTcpForwarding`, `PermitOpen` and `DisableForwarding` on the hop.
- RFC 4254 section 7.2, https://www.rfc-editor.org/rfc/rfc4254.txt - the `direct-tcpip` channel that every hop uses.
- OpenSSH 7.3 release notes, https://www.openssh.com/txt/release-7.3 - where `ProxyJump` and `Include` were introduced.
- OpenSSH 9.6 and 10.1 release notes, https://www.openssh.com/txt/release-9.6 - the shell-metacharacter and control-character hardening of user and host names.
- POSIX.1-2024 sh, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html - the `-c` contract that `ProxyCommand` relies on.
