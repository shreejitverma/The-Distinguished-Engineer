---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://man.openbsd.org/ssh"
  - "https://man.openbsd.org/ssh_config"
  - "https://man.openbsd.org/sshd_config"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd.c"
  - "https://www.openssh.com/releasenotes.html"
  - "https://raw.githubusercontent.com/lilydjwg/pssh/master/bin/pssh"
  - "https://raw.githubusercontent.com/lilydjwg/pssh/master/psshlib/cli.py"
  - "https://raw.githubusercontent.com/lilydjwg/pssh/master/psshlib/task.py"
  - "https://raw.githubusercontent.com/lilydjwg/pssh/master/psshlib/manager.py"
  - "https://raw.githubusercontent.com/lilydjwg/pssh/master/psshlib/psshutil.py"
  - "https://raw.githubusercontent.com/lilydjwg/pssh/master/README.md"
  - "https://docs.ansible.com/ansible/latest/command_guide/intro_adhoc.html"
  - "https://docs.ansible.com/ansible/latest/reference_appendices/config.html"
  - "https://docs.ansible.com/ansible/latest/collections/ansible/builtin/command_module.html"
  - "https://docs.ansible.com/ansible/latest/collections/ansible/builtin/shell_module.html"
  - "https://docs.ansible.com/ansible/latest/collections/ansible/builtin/raw_module.html"
  - "https://docs.ansible.com/ansible/latest/collections/ansible/builtin/ssh_connection.html"
  - "https://docs.ansible.com/ansible/latest/cli/ansible.html"
  - "https://docs.ansible.com/ansible/latest/inventory_guide/intro_patterns.html"
  - "https://raw.githubusercontent.com/ansible/ansible/devel/lib/ansible/cli/adhoc.py"
  - "https://raw.githubusercontent.com/ansible/ansible/devel/lib/ansible/cli/__init__.py"
  - "https://raw.githubusercontent.com/ansible/ansible/devel/lib/ansible/executor/task_queue_manager.py"
  - "https://raw.githubusercontent.com/ansible/ansible/stable-2.18/lib/ansible/executor/task_queue_manager.py"
  - "https://raw.githubusercontent.com/ansible/ansible/devel/lib/ansible/errors/__init__.py"
  - "https://raw.githubusercontent.com/ansible/ansible/devel/lib/ansible/plugins/strategy/__init__.py"
  - "https://raw.githubusercontent.com/ansible/ansible/devel/lib/ansible/plugins/strategy/linear.py"
  - "https://raw.githubusercontent.com/ansible/ansible/devel/lib/ansible/plugins/connection/ssh.py"
  - "https://man7.org/linux/man-pages/man1/xargs.1.html"
  - "https://man.freebsd.org/cgi/man.cgi?query=xargs&sektion=1&format=ascii"
  - "https://raw.githubusercontent.com/mirror/busybox/master/findutils/xargs.c"
  - "https://raw.githubusercontent.com/uutils/findutils/main/src/xargs/mod.rs"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2017-1000117"
  - "https://www.sec.gov/files/litigation/admin/2013/34-70694.pdf"
  - "https://raw.githubusercontent.com/lilydjwg/pssh/master/psshlib/version.py"
  - "https://raw.githubusercontent.com/ansible/ansible/stable-2.17/lib/ansible/executor/task_queue_manager.py"
  - "https://raw.githubusercontent.com/ansible/ansible/devel/lib/ansible/config/base.yml"
  - "https://raw.githubusercontent.com/ansible/ansible/devel/lib/ansible/executor/playbook_executor.py"
---

# Fleet Fan-Out: pssh and ansible Ad Hoc

> [!summary] Claim
> Fleet fan-out is bounded-concurrency `ssh` with a per-host verdict, and the tool that runs it (`xargs -P`, pssh, or `ansible` ad hoc) is only safe if it bounds parallelism, bounds time, keeps each host's output and status separate, and never lets the exit status 255 or a swallowed stdin turn a partial failure into apparent success.

Part of [Networking and SSH from the Shell](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: one local `ssh` process per host, at most N at a time (pssh `-p`, default 32; Ansible `-f`/forks, default 5; `xargs -P N`), each host's stdout, stderr and exit status stored separately and reported after the fact.
- Rule: every host gets exactly one verdict (ok, failed with a status, unreachable, timed out), the run exits non-zero unless every verdict is ok, and the number of verdicts is checked against the number of hosts.
- Trap: `ssh` exits 255 for its own failures, a remote command can exit 255 too, and a child that exits 255 makes `xargs` stop launching the rest of the fleet (POSIX.1-2024 XCU xargs, CONSEQUENCES OF ERRORS).
- Portability: `xargs -P` is not in POSIX.1-2024 (xargs must wait for each command), GNU, BSD and BusyBox all add it, and the exit status after a 255 abort is 124 in GNU and BusyBox and 1 in the BSD `xargs` on macOS.
- When not to use it: any change that must be ordered, idempotent, reversible or audited across more than a handful of hosts belongs in a playbook with batching and an abort threshold, not in an ad hoc one-liner.

## Mental model

```mermaid
flowchart LR
  A["operator shell<br/>fanout.sh -j N -t T -f hosts -- cmd"] --> B["host list<br/>validate, dedupe, keep order"]
  B --> C["pool of N slots<br/>xargs -P, pssh Manager, ansible forks"]
  C --> D1["worker 1<br/>ssh -n -T -- host1 cmd"]
  C --> D2["worker 2<br/>ssh -n -T -- host2 cmd"]
  C --> D3["worker N<br/>ssh -n -T -- hostN cmd"]
  D1 --> E1["sshd then sh -c<br/>command runs, exits rc"]
  D2 --> E2["connect refused<br/>ssh itself exits 255"]
  D3 --> E3["command still running<br/>deadline passes"]
  D1 -->|"out, err, rc"| F["per-host results<br/>one file set per host"]
  D2 -->|"255 = unreachable"| F
  D3 -->|"kill ssh = timeout"| F
  F --> G["aggregator<br/>host order, summary, exit bits"]
```

The operator's shell validates and de-duplicates the host list, then hands it to a pool that keeps at most N `ssh` processes alive; the pool is `xargs -P` in the lab, the `Manager` class in pssh, and the `TaskQueueManager` worker forks in Ansible.
Each worker runs one `ssh` for one host and ends in exactly one of three ways: the remote command finishes with a status, `ssh` fails before or during the session and exits 255, or the deadline passes and the worker kills the local `ssh`.
Every outcome is written to a per-host record rather than printed immediately, so nothing from different hosts interleaves and a failure of one host cannot stop the others.
The aggregator reads the records in host-list order, prints one verdict per host, and folds the verdicts into a single exit status that a caller (a CI job, a runbook, a pager) can trust.

## How it works

### One ssh per host, and the command is parsed twice

Every fan-out tool in this note reduces to "start `ssh [options] host command` for each host".
pssh builds the argument vector `ssh -T HOST -o NumberOfPasswordPrompts=1 -o SendEnv=PSSH_NODENUM ...` and appends the command as one final argument (pssh `bin/pssh`, `do_pssh`).
Before that, pssh's `__main__` joins the words you typed with `" ".join(args)`, so `pssh -h hosts echo 'a   b'` hands the remote shell the text `echo a   b` and prints `a b`.
The lab's `fanout.sh` does the same with `"$*"`, which POSIX.1-2024 XCU 2.5.2 defines as the positional parameters joined by the first character of `IFS` (a space when `IFS` is unset), and the lab's test "the command words are joined with spaces and parsed a second time by the remote shell" proves the effect with the stand-in `ssh`.
The local shell parsed your line first, the remote login shell parses the joined text second, and quoting for both is the whole difficulty; [[SSH-Remote-Command-Quoting]] owns that mechanism and this note only relies on it.
Ansible adds a third layer: `ansible host -a 'echo $HOME'` is parsed by the local shell, then by Ansible's own argument parser (`parse_kv` in `cli/adhoc.py`, `_play_ds`), then by the module, and the `command` module does not use a shell at all (see the module section below).

### Bounded concurrency: three implementations

`xargs -P N` is the minimal pool.
POSIX.1-2024 requires `xargs` to wait for each command before starting the next, and only encourages implementations to add a parallel option "but should still wait for termination of all of the children before xargs terminates normally" (POSIX.1-2024 XCU xargs, RATIONALE).
GNU `xargs` documents `-P max-procs` ("Run up to max-procs processes at a time; the default is 1", 0 means as many as possible) and adjusts the limit on `SIGUSR1` and `SIGUSR2` (GNU findutils `xargs(1)`, as of 2026-11); the BSD `xargs` documents `-P maxprocs` as "Parallel mode"; BusyBox builds it in when `FEATURE_XARGS_SUPPORT_PARALLEL` is set, which defaults to `y` (busybox `findutils/xargs.c`, config block), and caps `-P 0` at 100 processes ("let's not go crazy high", `xargs_main`).
BusyBox's `xargs_exec` shows the slot logic: when `G.running_procs >= G.max_procs` it blocks in `safe_waitpid(-1, ...)`, otherwise it polls with `wait_any_nohang`, so a finished child frees a slot immediately and the next host starts without waiting for the rest of a batch.
This is a sliding window, which matters because one slow host must not hold back the others.

pssh implements the pool itself in one Python process.
`Manager._start_tasks_once` pops tasks while `len(self.running) < self.limit`, and `Manager.run` loops on `self.iomap.poll(wait)` (a `select.poll` wrapper, with a `select.select` fallback chosen by `make_iomap`) until `self.running` and `self.tasks` are both empty (pssh `psshlib/manager.py`).
Each `Task.start` runs `Popen(self.cmd, stdin=PIPE, stdout=PIPE, stderr=PIPE, close_fds=False, preexec_fn=os.setsid, env=environ)` (pssh `psshlib/task.py`), so the `ssh` runs in its own session, which means no controlling terminal and a process group the manager can signal as a unit.
The default parallelism is `_DEFAULT_PARALLELISM = 32` (pssh `psshlib/cli.py`).

Ansible forks worker processes.
`TaskQueueManager` "handles the multiprocessing requirements of Ansible by creating a pool of worker forks, a result handler fork, and a manager object" (ansible `executor/task_queue_manager.py`, class docstring), takes `forks or 5` as its limit, and starts `min(self._forks, iterator.batch_size)` workers, so asking for more forks than hosts changes nothing.
An ad hoc command is a one-task play: `AdHocCLI._play_ds` returns `dict(name="Ansible Ad-Hoc", hosts=pattern, gather_facts='no', tasks=[mytask])` (ansible `cli/adhoc.py`).
The default module is `command` ("The default module for the ansible command-line utility is the ansible.builtin.command module", Ansible ad hoc guide) and the default strategy is `linear`, which for a single task means all hosts run that task in a pool of at most `forks` workers.
The ad hoc usage line in the `ansible` CLI reference has `-f FORKS` and `-l SUBSET` but no `serial` option; batching a rollout with an abort threshold (`serial`, `max_fail_percentage`) exists only for playbooks (ansible `plugins/strategy/linear.py` implements the `max_fail_percentage` check, and `executor/playbook_executor.py` `_get_serialized_batches` splits the hosts by `serial`).

### The per-host verdict: exit statuses in three layers

The status you see is the first of these that applies.

1. `ssh` itself: "ssh exits with the exit status of the remote command or with 255 if an error occurred" (OpenBSD `ssh(1)`, EXIT STATUS, as of 2026-11).
   Connection refused, timeouts, authentication failure and host-key failure are all 255.
2. The remote shell: 127 command not found, 126 found but not executable, above 128 for death by signal (POSIX.1-2024 XCU 2.8.2); `ssh` passes these through.
3. The remote command's own status, taken modulo 256.

The ambiguity is built in, and the tools say so.
The Ansible `ssh` connection plugin documents it: "The ssh CLI tool uses return code 255 as a 'connection error', this can conflict with commands/tools that also return 255 as an error code and will look like an 'unreachable' condition or 'connection error' to this plugin" (ansible `plugins/connection/ssh.py`, notes).
It even carries a list `b_NOT_SSH_ERRORS` of output patterns ("Traceback (most recent call last):", "PHP Parse error:", "chmod: invalid mode") that mark a 255 as not coming from ssh.
Retries are keyed to the same number: "Ansible retries connections only if it gets an SSH error with a return code of 255", with a default of 0 retries (Ansible `ssh_connection` plugin docs, option `reconnection_retries`, set by `retries` in `ansible.cfg` or `ANSIBLE_SSH_RETRIES`).

How each tool folds per-host statuses into one exit status differs, and the differences matter for automation:

- pssh (`bin/pssh`, end of `do_pssh`): exit 1 on a fatal manager error, else 3 if any process was killed (a negative status, which includes every timeout, because `Task._kill` sends `SIGKILL` to the process group), else 4 if any status is 255, else 5 if any status is non-zero, else 0.
  The checks are in that priority order, so one timed-out host hides every other kind of failure in the exit status.
- `ansible`: the strategy returns one of `RUN_OK` 0, `RUN_FAILED_HOSTS` 2 or `RUN_UNREACHABLE_HOSTS` 4, and unreachable wins: `StrategyBase.run` tests `unreachable_hosts` first and `failed_hosts` second (ansible `plugins/strategy/__init__.py`, `run`).
  The class constants are `RUN_OK = 0`, `RUN_ERROR = 1`, `RUN_FAILED_HOSTS = 2`, `RUN_UNREACHABLE_HOSTS = 4` in stable-2.17 and stable-2.18, and in devel an `ExitCode` enum where `HOST_UNREACHABLE = 4` and `PARSER_ERROR = 4  # FIXME: CLI-sourced, conflicts with HOST_UNREACHABLE` (ansible `errors/__init__.py`).
  `cli_executor` passes `cli.run()`'s value to `sys.exit` (ansible `cli/__init__.py`), so a script cannot tell "no hosts reachable" from "bad playbook syntax" by status 4 alone on devel.
- The lab's `fanout.sh` ORs bit flags instead: 1 no result recorded, 2 a command failed, 4 unreachable (or a remote 255), 8 timeout, so a caller can see every class that occurred in one number, and 64 for a usage error.

### Standard input: the quiet bug

`ssh` forwards its stdin to the remote command, so a loop that runs `ssh` reads the loop's own input.
The OpenBSD manual says of `-n`: "Redirects stdin from /dev/null (actually, prevents reading from stdin)" (`ssh(1)`, as of 2026-11).
It adds that the option must be used when `ssh` runs in the background.
In `while read -r host; do ssh "$host" cmd; done < hosts` the first `ssh` drains the rest of the file, the loop reads end-of-file, and exactly one host runs with no error.
The lab reproduces this with a stand-in that models the documented behavior (it drains stdin when `-n` is absent) in the test "a loop that runs ssh without -n lets the first host swallow the host list"; that test proves the model, and the manual page is the evidence for the real tool.
Each fan-out tool deals with stdin explicitly:

- The lab worker passes `-n` and also redirects `</dev/null`.
- pssh creates the child with `stdin=PIPE` and, when there is no input to send, calls `self.proc.stdin.close()` immediately (`Task.start`), so the remote side sees end-of-file; `pssh -I` reads all of its own stdin first and sends the same bytes to every host.
- GNU `xargs` redirects the command's standard input from `/dev/null` unless `-a file` is used (GNU `xargs(1)`, `-a`); POSIX.1-2024 XCU 2.9.3.1 does the same for an asynchronous list when job control is disabled ("the standard input for the subshell ... shall initially be assigned to an open file description that behaves as if /dev/null had been opened for reading only").

### Time: what ConnectTimeout does not bound

`ConnectTimeout` is "the timeout (in seconds) used when connecting to the SSH server, instead of using the default system TCP timeout. This timeout is applied both to establishing the connection and to performing the initial SSH protocol handshake and key exchange" (`ssh_config(5)`, as of 2026-11).
It does not cover user authentication, and it does not cover the command.
`ServerAliveInterval` defaults to 0, which means "these messages will not be sent" (`ssh_config(5)`), so by default a dead peer after the session starts is noticed only by TCP.
No `ssh` option bounds the running time of the remote command, so the fan-out tool must:

- pssh: `-t`, with a default of 60 seconds for the `pssh` command (`_DEFAULT_TIMEOUT = 60` in `bin/pssh`; the shared default in `cli.py` is 0).
  `Manager.check_timeout` computes the time left per task and `Task.timedout` calls `Task._kill`, which sends `SIGKILL` to `-self.proc.pid`, the whole process group created by `setsid`.
  The poll loop uses `if wait is None or wait < 1: wait = 1` with the comment "Opt for efficiency over subsecond timeout accuracy", so deadlines are enforced to about one second.
- Ansible: `-T` / `DEFAULT_TIMEOUT`, "the default timeout for connection plugins to use", default 10 (Ansible configuration reference), which is a connection timeout, plus `--task-timeout` for a task (`TASK_TIMEOUT`, default 0, meaning no limit) and `-B`/`-P` for an asynchronous task with polling.
- The lab: `-t SECONDS`, enforced by `fanout-one.sh` polling every 0.1 s and sending `SIGTERM` to the `ssh` pid it recorded.

Killing the local `ssh` ends the connection; it does not signal the remote command.
Whether the remote program stops depends on what it does with a closed channel, and on whether the session has a pseudo-terminal, whose hangup reaches the remote command.
Measured once against a real `sshd` (OpenSSH 10.6p2 client and server on one macOS host over the loopback interface, as of 2026-11), with the local `ssh` killed by `SIGTERM` 1.5 seconds into a remote `sleep 3` followed by a file write:

- `ssh -n host cmd`, no pseudo-terminal: the remote command ran to completion and wrote its file after the client was gone.
- `ssh -tt host cmd`, forced pseudo-terminal: the remote command never wrote its file, because the pseudo-terminal hangup killed it.
- `ssh -n host cmd` where the command writes to its standard output after the client is gone: the command died at that write (the channel is closed, so the write fails with `SIGPIPE`), and never reached its file write.

So the safe assumption is that a timed-out remote command without a pseudo-terminal keeps running until it next writes to its output.
pssh builds its `ssh` command with `-T` (`do_pssh` in `bin/pssh`), which disables pseudo-terminal allocation, so this is its normal case.

### Connection cost and the server's limits

Each `ssh` normally opens a new TCP connection and runs a key exchange and authentication, which is where most of the latency of a short command goes.
Ansible's default `ssh_args` is `-C -o ControlMaster=auto -o ControlPersist=60s`, so repeated tasks to the same host share one connection (Ansible `ssh_connection` plugin docs; [[SSH-Multiplexing-ControlMaster]] owns that mechanism), and it keeps `pipelining` off by default because it conflicts with `requiretty` under `sudo`.
pssh adds no multiplexing options of its own, so every task is a fresh connection unless you pass `-O ControlMaster=auto` and friends.

The server throttles unauthenticated connections.
`MaxStartups` defaults to `10:30:100`: with 10 unauthenticated connections `sshd` refuses new ones with probability 30 percent, rising linearly to certain refusal at 100 (`sshd_config(5)`).
`should_drop_connection` in `sshd.c` computes `p = 100 - rate; p *= startups - begin; p /= max - begin; p += rate` in integer arithmetic and drops the connection when `arc4random_uniform(100) < p`; a refused client receives "Not allowed at this time" on a best-effort write (`sshd.c`, `drop_connection`).
With 32 unauthenticated connections already pending on one `sshd`, the next one is refused with a probability the arithmetic gives as `70 * 22 / 90 + 30 = 47` percent (computed from the source, not measured against a live `sshd`).
The limit is per `sshd`, so a fan-out to 1000 separate hosts never sees it, but a fan-out through one bastion or `ProxyJump` host (see [[SSH-Config-and-ProxyJump]]) puts all connections through one `sshd`.
`MaxSessions` (default 10) caps sessions per connection, which is the multiplexing limit, and `LoginGraceTime` (default 120 seconds) is how long an unauthenticated connection keeps its `MaxStartups` slot.

### Output handling

pssh reads each task's pipes in 64 KiB chunks (`BUFFER_SIZE = 1 << 16`, `task.py`) and has four modes: files per host with `-o` and `-e`, inline aggregated output after the host finishes with `-i` (the whole output is held in memory, `self.outputbuffer += buf`), standard output only with `--inline-stdout`, and live output with `-P`, which prefixes each chunk with the host name and so can interleave hosts (`Task.handle_stdout`).
Ansible prints through a callback plugin; for ad hoc it picks `minimal`, or `oneline` for `-o` (`cli/adhoc.py`, `run`).
The lab buffers everything into per-host files and prints in host-list order after the pool drains, trading live feedback for output that is deterministic and diffable; the test "output follows the host file, not the order hosts finish" proves the ordering.
[[Output-Interleaving-and-Append-Atomicity]] covers why unsynchronized writers corrupt each other.

pssh's per-host environment variables (`PSSH_NODENUM`, `PSSH_NUMNODES`, `PSSH_HOST`) travel with `-o SendEnv=...`, but `AcceptEnv` on the server defaults to accepting nothing ("The default is not to accept any environment variables", `sshd_config(5)`), so on a default server the remote command never sees them.

### Targeting hosts

pssh takes `-h hostfile` (lines `[user@]host[:port]`, `#` comments stripped, blank lines skipped, `psshutil.read_host_file`), repeated `-H host`, and `-g glob` to filter.
Ansible targets by pattern against an inventory: `all`, `host1:host2`, `webservers:!atlanta`, `webservers:&staging`, wildcards such as `*.example.com`, and `-l`/`--limit` to narrow further; "If a host or group is not listed in your inventory, you cannot use a pattern to target it" (Ansible patterns guide).
`ansible --list-hosts` (the `listhosts` branch in `AdHocCLI.run`) prints the matched hosts without connecting, which is the ad hoc dry run.
`!`, `&` and `*` are shell metacharacters, so a pattern must be quoted: `ansible 'webservers:!atlanta' -a uptime`.
The lab's `-n` is the same idea: it prints the exact `ssh` line per host and runs nothing.

### Modules: command, shell, raw

- `ansible.builtin.command` (the ad hoc default) "will not be processed through the shell, so operations like "*", "<", ">", "|", ";" and "&" will not work. Also, environment variables are resolved via Python, not shell" (Ansible `command` module docs); use `argv` to avoid quoting, or `shell`.
- `ansible.builtin.shell` "runs the command through a shell (/bin/sh) on the remote node" (Ansible `shell` module docs), takes an `executable`, and is the module where quoting mistakes become command injection.
- `ansible.builtin.raw` "executes a low-down and dirty SSH command, not going through the module subsystem", needs no Python on the target, and is meant for bootstrapping Python or talking to devices (Ansible `raw` module docs).

`ansible all -m ansible.builtin.shell -a 'echo $TERM'` needs the single quotes so "the local shell retains the variable and passes it to Ansible" (Ansible ad hoc guide, quoting note).

### Hosts are data, and data is hostile

A host name that starts with `-` is read by `ssh` as an option, so `-oProxyCommand=...` becomes a command to run locally.
CVE-2017-1000117 (published 2017-10-05, NVD) is the Git instance: "a crafted ssh://... URL" could cause "any program that exists on the victim's machine" to be executed.
OpenSSH 9.6 (released 2023-12-18) added "countermeasures for programs that invoke ssh(1) with user or hostnames containing invalid characters", for the case where a `ProxyCommand`, `LocalCommand` or `match exec` uses `%u` or `%h` (OpenSSH release notes, 9.6).
On OpenSSH 10.6p2 here, `ssh -G -- -oProxyCommand=id` prints `hostname contains invalid characters` and does not connect, and `ssh -G -- examplehost` works, so `--` is accepted before the host (run on this host in 2026-11, not a lab assertion).
pssh itself puts the host directly after `-T` with no `--` (`cmd = ['ssh', '-T', host, ...]` in `bin/pssh` `do_pssh`), so its host file must be trusted or validated before use.
The defense is layered and the lab uses all of it: validate each name against `[A-Za-z0-9._@-]` and refuse a leading `-` before anything runs, pass `--` before the host, and let the client's own validation be the last line.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| ssh exit status for its own errors | 255 | `ssh(1)` EXIT STATUS (as of 2026-11) |
| Ansible default forks | 5 | Ansible configuration reference `DEFAULT_FORKS`; `task_queue_manager.py` `forks or 5` (as of 2026-11) |
| Ansible default connection timeout | 10 s | Ansible configuration reference `DEFAULT_TIMEOUT` (as of 2026-11) |
| Ansible default `ssh_args` | `-C -o ControlMaster=auto -o ControlPersist=60s` | `ssh_connection` plugin docs (as of 2026-11) |
| Ansible ssh retries on 255 | 0 by default | `ssh_connection` plugin docs (as of 2026-11) |
| Ansible `pipelining` default | false | `ssh_connection` plugin docs (as of 2026-11) |
| Ansible exit status, failed or unreachable | 2 failed, 4 unreachable, unreachable wins | `plugins/strategy/__init__.py` `run`, stable-2.17 and stable-2.18 constants (as of 2026-11) |
| pssh default parallelism | 32 | `psshlib/cli.py` `_DEFAULT_PARALLELISM` (lilydjwg/pssh, version.py says 2.3.6, as of 2026-11) |
| pssh default timeout for `pssh` | 60 s (0 means none) | `bin/pssh` `_DEFAULT_TIMEOUT` (as of 2026-11) |
| pssh exit statuses | 1 fatal, 3 killed, 4 any 255, 5 any other failure | `bin/pssh` end of `do_pssh` (as of 2026-11) |
| pssh read chunk | 65536 bytes | `psshlib/task.py` `BUFFER_SIZE` (as of 2026-11) |
| pssh timeout check granularity | about 1 s | `Manager.run` `wait = 1` (as of 2026-11) |
| sshd `MaxStartups` default | 10:30:100 | `sshd_config(5)` (as of 2026-11) |
| sshd `MaxSessions` default | 10 | `sshd_config(5)` (as of 2026-11) |
| sshd `LoginGraceTime` default | 120 s | `sshd_config(5)` (as of 2026-11) |
| Refusal probability at 32 unauthenticated connections, default `MaxStartups` | 47 percent | computed from `sshd.c` `should_drop_connection` integer arithmetic; not measured |
| `xargs` exit after a 255 child | 124 in GNU and BusyBox; 1 in macOS `xargs` | GNU `xargs(1)`; busybox `xargs_exec`; run on this host (macOS, `xargs` exited 1 after "exited with status 255; aborting"); GNU findutils 4.10.0 and BusyBox 1.37.0 measured in the shell matrix (124) |
| `xargs` exit after any child exits 1-125 | 123 in GNU and BusyBox, 1 on macOS | GNU `xargs(1)`; busybox `xargs_exec`; macOS run on this host (a child exiting 3 gave exit 1); GNU and BusyBox measured in the shell matrix (123) |
| Status of a `SIGTERM`-killed job seen by `wait` | 143 in bash, zsh, dash, posh, mksh, BusyBox; 271 in ksh93; 399 in yash | lab test "a killed job reports a shell-specific status ..." (143 and 271 run here on bash 3.2, bash 5.3, zsh, dash, ksh93u+; the test's probe also measured in the Debian and Alpine shell-matrix images in 2026-11: 143 for dash, bash, mksh, posh, BusyBox ash and zsh, 271 for ksh93u+m, 399 for yash) |
| Concurrency observed with `-j 3` over 6 one-second hosts | peak overlap 3 | lab test "-j caps how many ssh processes run at once" (run here, output `1 1 2 2 3 3`) |
| Concurrency observed with `-j 1` over 3 one-second hosts | peak overlap 1 | lab test "-j 1 runs the hosts one after another" |
| Knight Capital incident | 1 of 8 servers missed, about 45 minutes, over 460 million USD loss | SEC Release 34-70694 (2013-10-16), paragraphs 15 to 17 and the summary |
| OpenSSH hostname validation | added in 9.6, 2023-12-18 | OpenSSH release notes |

## Portability

The lab (17 tests) was run by the author on the shells below on macOS 27.3 (Darwin, arm64), and all 17 passed again under the host's default shell when this note was fact-checked in 2026-11.
The full suite was not run in the Linux matrix (Alpine with BusyBox, mksh, yash, bash 3.2 to 5.3; Debian with posh, ksh93u+m, mawk), but the killed-job probe from the last test was run there under every available shell, and those measurements fill the status column for the shells the author did not run.

| Shell | `fanout.sh` and the 17 tests | Killed-job status seen by `wait` | Notes |
|---|---|---|---|
| POSIX sh (spec) | defined by POSIX.1-2024 | "greater than 128", implementation-defined, may exceed 255 (XCU 2.8.2) | async list stdin is `/dev/null` only when job control is off (XCU 2.9.3.1); `wait` with no operands waits for all and exits 0 (XCU wait) |
| macOS bash 3.2.57 as `/bin/sh` | all passed | 143 | prints a "Terminated" notice to stderr for a killed background job; the worker redirects its runner subshell to `/dev/null` for this reason |
| bash 5.3.15 | all passed | 143 | none |
| zsh 5.9.2 native | all passed after the fix below | 143 | `status` is a read-only special parameter: `status=0` fails with "read-only variable: status" and the script exits 1 (found by running the lab); `$0` inside a function is the function name, so the script directory is captured at top level |
| zsh 5.9.2 `--emulate sh` | all passed | 143 | none |
| dash 0.5.13.5 (Homebrew) | all passed | 143 | the matrix's Debian dash is 0.5.12 and runs its own pass |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | all passed | 271 | `256 + N` encoding |
| ksh93u+m 1.0.10 | suite not run | 271 (`256 + N`), measured in the Debian matrix image | none known |
| mksh | suite not run | 143, measured in the Debian and Alpine matrix images | the test waits until the child has exec'd before killing it, because non-interactive mksh catches `SIGTERM` (measured in the shell matrix) |
| yash | suite not run | 399 (`384 + N`), measured in the Alpine matrix image | none known |
| posh | suite not run | 143, measured in the Debian matrix image | none known |
| BusyBox ash | suite not run | 143, measured in the Debian and Alpine matrix images | the test reads `/proc/PID/comm` before `ps -o comm= -p` |

| Utility | `-P` parallel | After a child exits 255 | After a child exits 1-125 | Empty input |
|---|---|---|---|---|
| POSIX.1-2024 `xargs` | not specified; commands run one at a time | write a diagnostic, stop (CONSEQUENCES OF ERRORS) | exit status 1-125 | runs the utility exactly once unless `-r` (DESCRIPTION) |
| GNU findutils `xargs` | `-P max-procs` | "stops immediately", exit 124 | exit 123 | runs the command once unless `-r` (measured, findutils 4.10.0) |
| BSD `xargs` (macOS, FreeBSD page) | `-P maxprocs` | stops after running invocations finish; exit 1 (measured on macOS) | exit 1 (measured on macOS) | does not run the command, unlike POSIX.1-2024 (FreeBSD page; macOS exit 0, nothing run, measured) |
| BusyBox `xargs` | `-P N` when `FEATURE_XARGS_SUPPORT_PARALLEL` (default `y`) | "exited with status 255; aborting", exit 124 (source, and measured on 1.37.0) | exit 123, keeps going (source, and measured) | runs the command once unless `-r` (measured, 1.37.0 in the shell matrix) |
| uutils `xargs` (findutils `src/xargs/mod.rs`, main branch, source only, as of 2026-11) | `-P` is accepted but its help text reads "[NOT IMPLEMENTED]" | "Command exited with code 255", stops, exit 124 | exit 123, keeps going | runs the command once unless `-r` |

The lab test "a bare xargs stops launching at the first child that exits 255" asserts 124 for GNU and BusyBox and 1 for the BSD `xargs`, chosen from what `xargs --version` and `--help` print.

## Worked example

The lab is [lab](../labs/11-fleet-fan-out-pssh-and-ansible-ad-hoc/).
`fake-ssh.sh` stands in for `ssh`: it parses `ssh`-style options, joins the command words with spaces, and runs them with `sh -c`, and the host name chooses the behavior (`down*` exits 255 with "Connection refused", `hang*` blocks for 30 seconds, `slow*` holds a slot for one second and records overlap).
It models documented `ssh` behavior and proves the fan-out logic; it does not prove `ssh` itself.

`fanout.sh` runs the pool with `xargs -n 1 -P "$jobs"`, one `fanout-one.sh` per host.
This is a simplified excerpt of the pool and aggregation in `fanout.sh`:

```sh
# xargs -P is not in POSIX.1-2024 ... The worker always exits 0, so xargs never aborts on 255.
printf '%s\n' "$hosts" | xargs -n 1 -P "$jobs" "${FANOUT_WORKER:-$here/fanout-one.sh}"

while IFS= read -r host; do
  read -r verdict rc <"$dir/$host.res"      # written by the worker
  case $verdict in
    ok) printf '%s [ok]\n' "$host" ;;
    failed) flags=$((flags | 2)); printf '%s [failed rc=%s]\n' "$host" "$rc" ;;
    unreachable) flags=$((flags | 4)); printf '%s [unreachable rc=%s]\n' "$host" "$rc" ;;
    timeout) flags=$((flags | 8)); printf '%s [timeout]\n' "$host" ;;
    *) flags=$((flags | 1)); printf '%s [no-result]\n' "$host" ;;
  esac
done <<EOT
$hosts
EOT
exit "$flags"
```

This is `fanout-one.sh` verbatim, the per-host worker:

```sh
#!/bin/sh
# fanout-one: run the remote command on ONE host, record the outcome, and always exit 0.
# Exiting 0 matters: xargs aborts the whole fleet when a child exits 255, which is exactly what
# ssh exits when it cannot connect. The outcome goes into "$FANOUT_DIR/HOST.res" instead.
# Usage (internal, called by fanout.sh through xargs): fanout-one.sh HOST
# Environment: FANOUT_DIR, FANOUT_CMD, FANOUT_SSH, FANOUT_CONNECT_TIMEOUT, FANOUT_TICKS.
host=$1
base=$FANOUT_DIR/$host
timed_out=0

# The runner subshell starts ssh, publishes its pid, waits for it, and publishes its status.
# Polling for the status file instead of kill -0 on the pid matters: a finished but unreaped
# child is a zombie, kill -0 succeeds on a zombie, and a shell that reaps lazily would then
# report a timeout for every fast host.
# The subshell stderr goes to /dev/null because bash 3.2 prints a "Terminated" job notice there
# when the command it started was killed by the deadline; ssh own stderr is captured below.
# -n: stdin from /dev/null, so ssh cannot swallow the host list; -T: no remote pty.
# BatchMode: never prompt; ConnectTimeout bounds the TCP connect and key exchange only.
# "--" ends option parsing so a host can never be read as an ssh option.
(
  "$FANOUT_SSH" -n -T -o BatchMode=yes -o "ConnectTimeout=$FANOUT_CONNECT_TIMEOUT" \
    -- "$host" "$FANOUT_CMD" >"$base.out" 2>"$base.err" </dev/null &
  echo "$!" >"$base.pid"
  wait "$!"
  echo "$?" >"$base.rc"
) 2>/dev/null &
runner=$!

# Deadline in 0.1 s ticks. No ssh option bounds how long a running command may take, so the
# caller does. The loop spawns no helper, so no sleeping process can outlive this script.
ticks=0
while [ ! -e "$base.rc" ]; do
  if [ "$FANOUT_TICKS" -gt 0 ] && [ "$ticks" -ge "$FANOUT_TICKS" ] && [ -s "$base.pid" ]; then
    read -r target <"$base.pid"
    timed_out=1
    kill "$target" 2>/dev/null
    break
  fi
  /bin/sleep 0.1
  ticks=$((ticks + 1))
done
wait "$runner"
read -r rc <"$base.rc"

# The numeric status of a killed job is shell-specific (128+N, 256+N or 384+N), so a timeout is
# recorded from the flag, never from the number.
if [ "$timed_out" -eq 1 ]; then
  echo "timeout 0" >"$base.res"
elif [ "$rc" -eq 0 ]; then
  echo "ok 0" >"$base.res"
elif [ "$rc" -eq 255 ]; then
  echo "unreachable 255" >"$base.res"
else
  echo "failed $rc" >"$base.res"
fi
exit 0
```

Running the first lab test by hand (host file `ok1`, `fail1`, `down1`, `ok2`; `-j 1` so the order is fixed) printed this on the author's host:

```sh
fanout.sh -j 1 -d out -f hosts -- 'case "$FAKE_HOST" in fail*) exit 3 ;; esac; echo "up $FAKE_HOST"'
```

```text
ok1 [ok]
ok1: up ok1
fail1 [failed rc=3]
down1 [unreachable rc=255]
down1 (stderr): ssh: connect to host down1 port 22: Connection refused
ok2 [ok]
ok2: up ok2
summary ok=2 failed=1 unreachable=1 timeout=0 no-result=0 total=4
```

The exit status is 6 (failed 2 OR unreachable 4), and `ok2` ran after `down1` returned 255, which a bare `xargs` would not have allowed.
The same hosts through a bare `xargs -n 1 -I{} fake-ssh.sh -n -- {} true` with `down1` first print the host's error, then `xargs: ...fake-ssh.sh: exited with status 255; aborting`, exit 1 on macOS, and `ok1` and `ok2` never start (test 2).
`-n` on the same hosts prints `ok1: ssh -n -T -o BatchMode=yes -o ConnectTimeout=10 -- ok1 'echo it'\''s'` for the command `echo "it's"`, and the test round-trips that quoted word through `eval` to confirm it reconstructs the original string.
With `-j 3` over six `slow` hosts the recorded overlap counts, sorted, were `1 1 2 2 3 3`, so the peak is exactly the pool size.
With `-t 1` a `hang1` host prints `hang1 [timeout]`, the run exits 8, and the test then proves the recorded `ssh` pid no longer exists.
In the bats run on this host all 17 tests passed with `/bin/sh` (bash 3.2.57) as the shell under test, and again under `zsh`, `zsh --emulate sh`, `dash`, `ksh` (93u+) and bash 5.3.15; the full suite has not been run under the remaining shells (see Portability).

## Pitfalls

> [!warning] A 255 aborts the whole pool
> Trigger: `xargs -P N ssh host cmd` (or `-I{}`) where one host is down, so that `ssh` exits 255.
> Symptom: `xargs: ssh: exited with status 255; aborting`, the remaining hosts never run, and the exit status (124 in GNU and BusyBox, 1 in BSD) looks like an ordinary failure.
> Fix: wrap the call so the child always exits 0 and records its status elsewhere, as `fanout-one.sh` does, or deliberately use the 255 as a stop signal as POSIX.1-2024 intends ("allows a utility being used by xargs to tell xargs to terminate").

> [!warning] A remote 255 is indistinguishable from a connection error
> Trigger: a remote command that exits 255 (a PHP fatal error, a script that does `exit -1`).
> Symptom: the host is reported unreachable or retried, and Ansible's own plugin warns this "will look like an 'unreachable' condition".
> Fix: normalize inside the remote command, for example `cmd; rc=$?; [ "$rc" -eq 255 ] && rc=254; exit "$rc"`, or classify by stderr as well as by status; the lab's test "an exit of 255 from the remote command looks exactly like an ssh failure" pins the ambiguity.

> [!warning] ssh eats the host list
> Trigger: `while read -r h; do ssh "$h" cmd; done < hosts` without `-n`.
> Symptom: only the first host runs, exit status 0, no error.
> Fix: `ssh -n`, `ssh ... </dev/null`, or read the list on a different descriptor (`while read -r h <&3; do ...; done 3<hosts`).

> [!warning] Two shells parse the command
> Trigger: `ansible all -a "echo $HOME"` or `pssh -h hosts echo "$PATH"`.
> Symptom: every host prints the operator's value, not its own; `!` triggers history expansion in an interactive bash, `&` backgrounds the command, and `*` is globbed locally.
> Fix: single-quote the command and the Ansible pattern, and quote again for the remote shell when the arguments contain spaces; the lab's quoting tests show `LOCAL` for the double-quoted form and each host's own name for the single-quoted form.

> [!warning] The command module has no shell
> Trigger: `ansible all -a 'ps aux | grep nginx'` or any redirect, glob, `;` or `&&`.
> Symptom: the pipe characters reach `ps` as arguments and it fails or prints the wrong thing; the documentation says these operators "will not work".
> Fix: `-m ansible.builtin.shell`, with the quoting care that implies, or restructure the command so it needs no shell.

> [!warning] pssh kills long commands at 60 seconds
> Trigger: `pssh -h hosts 'apt-get upgrade -y'` without `-t`.
> Symptom: `[FAILURE] host Timed out` after a minute (pssh may also add "Killed by signal 9"), and exit status 3 for the whole run, which outranks every other failure kind.
> Fix: pass `-t 0` or a deliberate limit; assume the remote process may still be running (measured against a real `sshd`: without a pseudo-terminal it keeps running until it next writes to its output) and check before retrying a non-idempotent command.

> [!warning] Fan-out through one bastion hits MaxStartups
> Trigger: 32 or more simultaneous connections through one `sshd` (a bastion, or many sessions to one host) with the default `10:30:100`.
> Symptom: intermittent connection failures, 255 for those hosts, and `drop connection ... MaxStartups` in the server log; the arithmetic predicts about 47 percent refusals at 32.
> Fix: lower `-p`/`-f`, reuse connections with `ControlMaster`, retry only 255 with backoff, or raise `MaxStartups` on the bastion.

> [!warning] Partial rollout, nobody noticed
> Trigger: a manual fan-out where one host is skipped and nothing counts verdicts.
> Symptom: in the Knight Capital incident of 2012-08-01, "one of Knight's technicians did not copy the new code to one of the eight SMARS computer servers", seven servers ran the new code, the eighth ran the old and defective code, and the firm lost "more than $460 million" in about 45 minutes (SEC Release 34-70694).
> Fix: count verdicts against the host list, exit non-zero on any gap (the lab's `no-result` verdict and the test "a host whose worker recorded nothing is reported, never counted as success"), and verify a version or checksum on every host after the change.

> [!warning] Host names are option injection
> Trigger: host names read from a file, inventory, cloud API or user input and passed to `ssh` unchecked.
> Symptom: `-oProxyCommand=...` runs a local command (the CVE-2017-1000117 class), or a name with shell metacharacters reaches a `ProxyCommand` that expands `%h`.
> Fix: validate the character set, refuse a leading `-`, pass `--`, and run a client new enough to validate names itself (OpenSSH 9.6 or later).

> [!warning] Duplicate hosts and shared result files
> Trigger: a host listed twice, or two group patterns that overlap.
> Symptom: the command runs twice (a restart or an increment twice), and tools that key results by host name overwrite or interleave records.
> Fix: de-duplicate before the pool starts, as the lab does, and make the command idempotent anyway.

> [!warning] Reserved names and lazy reaping in the controller script
> Trigger: a controller script that names a variable `status` (read-only in zsh), reads `$0` inside a function (the function name in native zsh), or polls a child with `kill -0` (which succeeds on a zombie, so a finished host can look alive until its status is collected).
> Symptom: "read-only variable: status" and exit 1 under zsh (found while writing the lab); false timeouts on shells that reap lazily (reasoned from the `kill(2)` contract, not demonstrated here).
> Fix: avoid reserved names, capture `$0` at top level, and poll a status file written by a runner that has already waited, as `fanout-one.sh` does.

## Security and robustness

- Host keys: never turn off `StrictHostKeyChecking` fleet-wide to make a fan-out quiet; Ansible exposes `HOST_KEY_CHECKING` precisely so you can see what you are disabling.
  Distribute known hosts or use host certificates ([[SSH-Certificates]]); `BatchMode=yes` makes an unknown host fail closed instead of prompting ("user interaction such as password prompts and host key confirmation requests will be disabled", `ssh_config(5)`).
- Prompts: with no terminal, pssh sets `SSH_ASKPASS` to its own client and a fake `DISPLAY` (`Task.start`), and `-A` starts a local password server; prefer keys and an agent ([[ssh-agent-and-Forwarding]]) over passwords, and never forward the agent to hosts you do not control.
- Blast radius: the operator account can run anything on every host at once.
  Use a dedicated key, restrict it on the server with `command=` or a certificate's principals, and keep an audit log of the command line and the verdict for every run.
- Injection: validate host names and quote the command for the remote shell; the `shell` module is the dangerous one because the command string is executed by `/bin/sh`.
- Secrets: do not put passwords or tokens on the command line, where `ps` on the controller shows them; pssh and Ansible read passwords through a socket or prompt, not argv.
- Resource limits: pssh uses three pipes per running task (`Popen` with `PIPE` for stdin, stdout, stderr) plus the `ssh` binary's own descriptors, so raise the descriptor limit when you raise `-p` ([[Bounded-Job-Pools]]).
- Output files: per-host output can contain secrets; create the results directory fail-closed (the lab uses plain `mkdir`, which refuses an existing directory) and give it restrictive permissions.
- Cleanup: the lab never leaves a process behind; a timeout kills the `ssh` it started, `wait` reaps it, and a test proves the recorded pid is gone.

## The principal's view

The decision is not which tool but what the operation is allowed to do to the fleet.
Read-only inspection (versions, disk, a config checksum) is the legitimate home of ad hoc fan-out: it is idempotent, a partial result is still information, and a wrong command costs nothing.
For anything that changes state, the questions are blast radius, ordering and reversibility: a playbook with `serial`, a canary host, a `max_fail_percentage` abort and a verification step beats a faster one-liner every time, because the failure you are buying insurance against (Knight's eighth server) is silent partial application.
The trade-off you accept is latency and ceremony in exchange for a bounded failure.

Concurrency should be chosen, not defaulted.
Ansible's 5 and pssh's 32 are historical defaults; the right number depends on the controller's descriptors and CPU, the server-side `MaxStartups`, any bastion in the path, and how much simultaneous load the targets can absorb (a fleet-wide restart at forks 100 is a self-inflicted outage).
Start with one host, then a small batch, then the rest, and make the tool refuse to continue past a failure threshold.

Switch tools when the shape changes:

- Hundreds to thousands of hosts, or a need for continuous convergence: a pull-based or agent-based system, or an orchestrator with its own inventory and rollout controller, so the operator's laptop is not the single point of failure and the connection fan-out is not your bottleneck.
- Ephemeral or immutable hosts: replace instances instead of mutating them, and keep ssh for diagnosis.
- Complex logic or data handling: a Python or Go program with a real SSH library, where per-host state, retries and structured results are data, not text parsed from a log.
- A handful of hosts, once: a plain `for` loop with `-n`, `--` and a counter is fine; do not build a framework.

Whatever you use, insist on three properties: a per-host verdict you can count, a bounded runtime for every host, and an exit status that is non-zero unless all verdicts are ok.
Those are the properties the lab's tests assert, and they are the ones that are missing when a fleet change goes quietly wrong.

## Interview questions

> [!question] L5: What does `ssh host cmd` exit with when the connection is refused, and when the command exits 3?
>
> > [!success]- Answer
> > It exits 255 when ssh itself fails (refused connection, authentication failure, host key failure).
> > It exits 3 when the remote command exits 3, because ssh returns the remote command's status.
> > The two ranges overlap at 255, so a remote command that exits 255 looks like a connection failure.
> >
> > Follow-up: How would you make a remote 255 distinguishable?

> [!question] L5: Why does `while read -r h; do ssh "$h" uptime; done < hosts` run only the first host?
>
> > [!success]- Answer
> > ssh reads its standard input and forwards it to the remote command, and here that input is the rest of the host file.
> > The first ssh consumes the remaining lines, so the loop's next `read` sees end-of-file.
> > Use `ssh -n`, redirect `</dev/null`, or read the list from another descriptor.
> >
> > Follow-up: Why is `ssh host cmd &` in a script not affected the same way?

> [!question] L5: What is the difference between `ansible all -a 'uptime | cut -d, -f1'` and the same line with `-m shell`?
>
> > [!success]- Answer
> > The default module is `command`, which does not use a shell, so `|` is just an argument to `uptime` and the command fails or prints something unintended.
> > The `shell` module runs the string through `/bin/sh` on the target, so the pipe works.
> > The cost of `shell` is that quoting mistakes become command injection.
> >
> > Follow-up: What does the `argv` parameter of `command` buy you?

> [!question] L6: Predict the output and the exit status.
>
> ```sh
> printf 'a\nb\nc\n' | xargs -n 1 -I{} sh -c 'echo run {}; [ {} = a ] && exit 255; exit 0'
> ```
>
> > [!success]- Answer
> > Standard output is `run a` only.
> > `xargs` then writes a diagnostic to standard error ("exited with status 255; aborting") and never starts `b` or `c`.
> > POSIX.1-2024 requires it to stop, GNU and BusyBox exit 124, and the BSD `xargs` on macOS exits 1.
> > GNU findutils 4.10.0 also warns first that `--max-args` and `--replace` are mutually exclusive and ignores the `-n 1` (measured in the shell matrix), because `-I` already implies one line per invocation.
> >
> > Follow-up: Change the script so that all three hosts run and the failure of `a` is still reported.

> [!question] L6: Debug this fan-out script. What is wrong?
>
> ```sh
> #!/bin/sh
> cmd=$1
> for h in $(cat hosts); do
>   ssh $h $cmd &
> done
> wait
> echo done
> ```
>
> > [!success]- Answer
> > Parallelism is unbounded, so 5000 hosts start 5000 ssh processes and trip `MaxStartups` and descriptor limits.
> > `$(cat hosts)` and `$h` and `$cmd` are unquoted, so they split on whitespace and glob, and a host beginning with `-` is parsed as an ssh option (use `--` and validate).
> > `wait` with no operands waits for every job and exits 0 (POSIX.1-2024 XCU wait), so failures are lost, and nothing records which host produced which output.
> > There is no timeout, output from all hosts interleaves, and the final `echo done` prints regardless of outcome.
> >
> > Follow-up: Rewrite it with a pool, per-host result files and a meaningful exit status.

> [!question] L6: Why does `ConnectTimeout=5` not stop a command that hangs on the remote host?
>
> > [!success]- Answer
> > `ConnectTimeout` applies to establishing the TCP connection and the initial protocol handshake and key exchange.
> > Once the session is running, the command's duration is unbounded as far as that option is concerned.
> > `ServerAliveInterval` detects a dead peer but defaults to 0, and neither bounds a command that is alive and slow.
> > The fan-out tool must enforce a deadline, as pssh `-t` does with `SIGKILL`, or `timeout` on the remote command.
> >
> > Follow-up: What happens to the remote process when the local ssh is killed?

> [!question] L6: Ansible `forks` defaults to 5 and pssh `-p` to 32. What breaks if you set 500?
>
> > [!success]- Answer
> > On the controller, descriptors and memory: pssh holds three pipes per task, Ansible forks a worker per host-task.
> > On the network path, a shared bastion's `sshd` refuses unauthenticated connections with rising probability beyond `MaxStartups` start (10 by default).
> > On the targets, a fleet-wide simultaneous action can itself be the outage.
> > Raise parallelism only with measured headroom and a canary.
> >
> > Follow-up: Compute the refusal probability at 32 connections with `10:30:100`.

> [!question] L7+: Design a safe way to run a state-changing command on 5000 hosts from a shell.
>
> > [!success]- Answer
> > Make the command idempotent and check mode or a read-only probe first.
> > Run on one canary, verify, then a small batch, then widen, with a failure threshold that stops the rollout (the role of `serial` and `max_fail_percentage` in a playbook).
> > Bound concurrency and per-host time, validate host names, and record one verdict per host so the count of verdicts must equal the count of hosts.
> > Verify the end state on every host (version or checksum), exit non-zero on any gap, and keep the run log.
> > At this scale prefer an orchestrator over a shell loop, because the controller becomes a single point of failure.
> >
> > Follow-up: What would you change if some hosts are behind a bastion?

> [!question] L7+: Ansible returns 4 when any host is unreachable and 2 when hosts only failed, not the OR of the two. What does that cost a caller, and how would you design it instead?
>
> > [!success]- Answer
> > The strategy tests unreachable first and failed second and returns one value, so a run with both classes reports only 4, and on devel the value 4 also names a parser error.
> > A caller cannot tell "one host was down" from "half the fleet failed" by status alone.
> > Use bit flags that OR together (as the lab does with 2, 4, 8) or return a structured per-host report and derive the status from it.
> >
> > Follow-up: Why must flag values be powers of two for that to work?

> [!question] L7+: What does the Knight Capital deployment failure teach about the design of a fan-out tool?
>
> > [!success]- Answer
> > A manual rollout reached seven of eight servers and no one counted, so the old code on the eighth server processed live orders.
> > A fan-out tool should make partial application impossible to miss: one verdict per host, a total that must equal the inventory, a non-zero exit on any gap, and a post-change verification pass independent of the deploy command.
> > It should also support a second reviewer's checklist, because the SEC found no written procedure required a review.
> >
> > Follow-up: Which part of that is tooling and which part is process?

## Related

Prerequisites: [[SSH-Remote-Command-Quoting]]

Next: [[SSH-Multiplexing-ControlMaster]]

See also: [[SSH-Config-and-ProxyJump]], [[ssh-agent-and-Forwarding]], [[SSH-Certificates]], [[SSH-Protocol-and-Keys]], [[xargs-P]], [[xargs-and-Argument-Batching]], [[GNU-parallel]], [[Bounded-Job-Pools]], [[Timeouts-in-Scripts]], [[Exit-Status-and-Wait-Status]], [[Output-Interleaving-and-Append-Atomicity]], [[Quoting-Backslash-Single-and-Double]]

## Further reading

- [POSIX.1-2024 xargs](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html): the 255 rule, the sequential requirement and the exit status table.
- [POSIX.1-2024 Shell Command Language, 2.8.2 and 2.9.3.1](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): exit status of commands killed by a signal, and stdin of an asynchronous list.
- [ssh(1)](https://man.openbsd.org/ssh): `-n`, `-T` and the 255 exit status.
- [ssh_config(5)](https://man.openbsd.org/ssh_config): `BatchMode`, `ConnectTimeout`, `ServerAliveInterval`.
- [sshd_config(5)](https://man.openbsd.org/sshd_config): `MaxStartups`, `MaxSessions`, `LoginGraceTime`, `AcceptEnv`.
- [sshd.c](https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd.c): `should_drop_connection`, the exact `MaxStartups` arithmetic.
- [OpenSSH release notes](https://www.openssh.com/releasenotes.html): the 9.6 hostname and username validation countermeasures.
- [pssh source (lilydjwg/pssh)](https://github.com/lilydjwg/pssh): `bin/pssh`, `psshlib/manager.py`, `psshlib/task.py`; the clearest small implementation of the pool, timeout and exit-status logic.
- [Ansible ad hoc commands](https://docs.ansible.com/ansible/latest/command_guide/intro_adhoc.html): forks, `command` versus `shell`, quoting.
- [Ansible ssh connection plugin](https://docs.ansible.com/ansible/latest/collections/ansible/builtin/ssh_connection.html): `ssh_args`, retries, pipelining, the 255 caveat.
- [Ansible task_queue_manager.py](https://github.com/ansible/ansible/blob/devel/lib/ansible/executor/task_queue_manager.py): worker pool and `forks or 5`.
- [GNU xargs(1)](https://man7.org/linux/man-pages/man1/xargs.1.html): `-P`, exit statuses 123 to 127.
- [BusyBox xargs.c](https://github.com/mirror/busybox/blob/master/findutils/xargs.c): `xargs_exec`, the slot logic and the 255 handling.
- [uutils findutils xargs](https://github.com/uutils/findutils/blob/main/src/xargs/mod.rs): the `-P` stub, the 255 handling and the exit-status mapping.
- [SEC Release 34-70694, Knight Capital](https://www.sec.gov/files/litigation/admin/2013/34-70694.pdf): the primary account of a partial deployment.
- [NVD CVE-2017-1000117](https://nvd.nist.gov/vuln/detail/CVE-2017-1000117): host-name option injection into `ssh`.
