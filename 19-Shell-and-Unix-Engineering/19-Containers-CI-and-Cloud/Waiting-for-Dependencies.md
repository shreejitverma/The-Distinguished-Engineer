---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sleep.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/timeout.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/date.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/connect.html"
  - "https://tiswww.case.edu/php/chet/bash/bashref.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/timeout.c"
  - "https://raw.githubusercontent.com/vishnubob/wait-for-it/master/wait-for-it.sh"
  - "https://raw.githubusercontent.com/eficode/wait-for/master/wait-for"
  - "https://docs.docker.com/compose/how-tos/startup-order/"
  - "https://docs.docker.com/reference/cli/docker/compose/up/"
  - "https://man7.org/linux/man-pages/man2/connect.2.html"
  - "https://man7.org/linux/man-pages/man2/listen.2.html"
  - "https://www.kernel.org/doc/html/latest/networking/ip-sysctl.html"
  - "https://man.openbsd.org/nc"
  - "https://curl.se/docs/manpage.html"
  - "https://kubernetes.io/docs/concepts/workloads/pods/init-containers/"
  - "https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/"
  - "https://aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter/"
  - "https://www.kernel.org/doc/html/v6.12/networking/ip-sysctl.html"
  - "https://raw.githubusercontent.com/compose-spec/compose-spec/main/spec.md"
  - "https://magicant.github.io/yash/doc/redir.html"
  - "https://man7.org/linux/man-pages/man7/pid_namespaces.7.html"
---

# Waiting for Dependencies

> [!summary] Claim
> A startup wait is a bounded retry loop around a probe that checks the layer you actually depend on (an accepted connection is not a working service), runs under a deadline, backs off with jitter, stays killable while it sleeps, fails closed, and ends in `exec` of the real program.

Part of [Containers, CI, and Cloud](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `until PROBE; do sleep N; done` under a deadline, where PROBE is one bounded attempt (`connect(2)`, an `nc -z -w` call, a `curl` request, a `test -e`) whose exit status says ready or not ready.
- Rule: probe the layer you need (the application protocol, not just the TCP port), bound every attempt and the whole wait, sleep in the background and `wait` so a `SIGTERM` is not deferred, and on timeout exit non-zero without starting the application.
- Trap: a port that accepts connections is not a ready service, because the kernel completes the handshake from the listen queue before any process calls `accept(2)`; and `wait-for-it.sh` runs your command after a timeout unless you pass `-s`.
- Portability: POSIX gives you `until`, `test`, integer `sleep`, `wait`, and (new in POSIX.1-2024) `timeout`; `/dev/tcp` is a bash, ksh93, and yash extension, `date +%s` and fractional `sleep` are not in POSIX, and `nc` is several programs with different flags.
- When not to use it: when the orchestrator already orders startup on a real health signal (Compose `service_healthy`, Kubernetes readiness) or when the application can retry its own connection, which it must be able to do anyway after startup.

## Mental model

```mermaid
flowchart TD
  A["entrypoint starts<br/>dependency may not exist yet"] --> B["one bounded probe attempt<br/>connect, request or test -e"]
  B -->|"refused, timeout, loading"| C{"deadline passed?"}
  B -->|"exit 0: ready"| G["exec the application<br/>same PID, signals reach it"]
  C -->|"no"| D["pick delay<br/>fixed, doubled, jittered, clipped"]
  D --> E["sleep in background<br/>then wait on it"]
  E --> B
  C -->|"yes"| F["exit 124 with a diagnostic<br/>the application never starts"]
  E -.->|"TERM or INT"| H["trap kills the sleeper<br/>exit 143 or 130"]
```

The entrypoint makes one bounded probe attempt, and only an exit status of 0 leads to the `exec` of the application.
A failed attempt asks whether the deadline has passed; if not, the delay is chosen (fixed, doubled up to a cap, jittered, and clipped to the remaining budget) and the loop sleeps in a background process while the shell blocks in `wait`.
The dotted arrow is the reason for the background sleep: a trapped `SIGTERM` interrupts `wait` immediately, so the loop can kill the sleeper and exit, where a foreground `sleep` would delay the trap until it finished.
The two exits on the right are deliberately different: success replaces the shell with the application, and timeout is a distinct non-zero status so the supervisor sees a failed start and applies its own restart policy.

## How it works

### What "ready" can mean, bottom to top

A dependency becomes usable in stages, and each probe checks exactly one stage.

1. Name resolution: the hostname resolves.
   A Kubernetes init container that loops on `nslookup` checks only this stage, which is what the Kubernetes init-containers page shows in its example (`until nslookup myservice...; do ... sleep 2; done`).
2. Port reachable: `connect(2)` succeeds.
   `ECONNREFUSED` means "no one listening on the remote address" and `ETIMEDOUT` means the attempt timed out (connect(2) man page, Linux man-pages); POSIX.1-2024 lists both for `connect()` (`ECONNREFUSED`: "The target address was not listening for connections or refused the connection request").
3. Process accepting: some process has called `accept(2)` or will.
   `listen(2)` "marks the socket ... as a passive socket" and the `backlog` argument "defines the maximum length to which the queue of pending connections ... may grow" (listen(2) man page).
   Since Linux 2.2 that queue holds completely established connections, so a client's `connect()` succeeds while the server is still loading and has never called `accept(2)` (listen(2) man page, NOTES).
   The lab's `mute` mode shows this: `svc probe tcp` prints `open` and `svc probe app` prints `silent` against a socket that listens and never accepts.
4. Protocol ready: the server answers a request correctly.
   A `READY` banner, an HTTP 200 on a health path, a `PING`/`PONG`, or `pg_isready` (which the Docker Compose documentation uses as its `healthcheck` test) checks this stage.
   The lab's slow-start listener shows the gap: the port is open, the first answer is `loading`, and `ready` arrives later.
5. Semantically ready: migrations are applied, caches are warm, the replica has caught up.
   No generic probe exists for this stage; the dependency has to publish it (a readiness endpoint, a marker file, a `service_completed_successfully` job).

A port check is the cheapest probe and the one most often shipped, and it is correct only when the service listens strictly after it is ready.

### The probe: one bounded attempt

Every probe attempt must end by itself.
The loop's deadline cannot help an attempt that blocks inside `connect(2)`.

- `/dev/tcp/host/port` is a bash redirection: "If host is a valid hostname or Internet address, and port is an integer port number or service name, Bash attempts to open the corresponding TCP socket", and "A failure to open or create a file causes the redirection to fail" (Bash Reference Manual, Redirections).
  It is a compile-time option (`--enable-net-redirections`, Bash Reference Manual, Optional Features), and it has no timeout argument.
  A connect to an address that silently drops SYN packets therefore blocks for the kernel's connect timeout: with the Linux default `tcp_syn_retries` of 6 (and the default `tcp_syn_linear_timeouts` of 4) the final timeout "will happen after 131seconds" (kernel `ip-sysctl` documentation, the same text in v6.12, v6.18, and latest, as of 2026-11).
  Wrap it in `timeout` when the target can be a black hole.
  yash implements the same pathnames as "socket redirection", which its manual calls "yash's extension that is not defined in POSIX" ([yash manual, Redirection](https://magicant.github.io/yash/doc/redir.html)); in the shell matrix yash 2.58.1 opened an open loopback port this way, also under `yash -o posix`.
- `nc -z -w SECONDS host port` is the common external probe.
  The OpenBSD `nc(1)` page defines `-z` as "Only scan for listening daemons, without sending any data to them" and `-w` as "Connections which cannot be established or are idle timeout after timeout seconds".
  This is a port-stage check only, by construction.
- `curl` is the protocol-stage probe for HTTP.
  `--connect-timeout` bounds the connection phase, `--max-time` bounds the whole transfer, and `-f` / `--fail` turns an HTTP status of 400 or more into exit code 22 with no body (curl manual).
  Without `-f`, "curl does not consider HTTP response codes to indicate failure", so a `503` from a half-started service counts as success.
- `test -e FILE`, `test -S SOCKET`, and `test -s FILE` check the file system.
  `-S` "is true if pathname resolves to an existing directory entry for a socket" (POSIX.1-2024 `test`), which is how you wait for a Unix-domain socket that a daemon creates after it is ready to accept.
  A socket file can exist before the daemon calls `listen(2)`, so `-S` is a hint for the file-appears stage, and a real connect is the proof.
- The lab's `svc probe app HOST PORT TIMEOUT_MS` connects, waits for a banner with `poll(2)`, and prints `refused`, `silent`, `loading`, or `ready`.

### The loop: `until`, a deadline, and a delay

POSIX.1-2024 XCU 2.9.4.6 defines `until`: "The `until` loop shall continuously execute one compound-list as long as another compound-list has a non-zero exit status."
The bare loop `until PROBE; do sleep 1; done` never ends if the dependency never appears, so a real wait carries a budget.

The lab's `wait-for.sh` takes the budget as a deadline, `deadline=$((start + total))`, using `date +%s`.
POSIX.1-2024 `date` has no conversion specification for seconds since the Epoch, so `date +%s` is a widespread extension rather than a portable call (the fetched `date` page contains no such specification).
The two reference scripts do the same: `wait-for-it.sh` records `date +%s` before and after, and eficode `wait-for` computes `TIMEOUT_END=$(($(date +%s) + TIMEOUT))`.
The alternatives are to count attempts (the elapsed time is then `attempts * (delay + probe time)`, which needs every probe to be bounded) or to wrap the whole wait in `timeout`.

After a failed attempt the loop computes the remaining budget, picks a delay, and clips it: `[ "$pause" -le "$left" ] || pause=$left`.
Without the clip an interval of 10 s with a budget of 2 s overshoots by 8 s; the lab asserts the clipped run finishes inside 6 s.

POSIX `sleep` takes "a non-negative decimal integer", so `sleep 0.2` is outside the specification (POSIX.1-2024 `sleep`).
macOS `/bin/sleep 0.2` accepted it in the measurement for this note (macOS 27.3), as did GNU coreutils 9.7 `sleep` and BusyBox 1.37.0 `sleep` in the shell matrix images, and the lab uses whole seconds so every shell and platform behaves the same.

### Backoff and jitter

A fixed 1 s interval is right for one waiter and wrong for a fleet.
When a dependency restarts, N clients that all retry on a fixed schedule hit it together every time.
The AWS Architecture Blog (Marc Brooker, "Exponential Backoff And Jitter") describes "capped exponential backoff" (multiply the backoff by a constant after each attempt, up to a maximum) and finds it "helps a small amount, but doesn't solve the problem" because the retries still cluster; adding random jitter spreads them, and "in the case with 100 contending clients, we've reduced our call count by more than half".
The post names the variants "Full Jitter" (sleep a random amount up to the capped backoff), "Equal Jitter", and "Decorrelated Jitter".

`wait-for.sh -b` doubles the delay on each failed attempt up to `-m`, and `-j` applies full jitter: a random whole number of seconds in `[0, delay]`.
`wait-for.sh -S 6 -i 1 -m 8 -b` prints `1 2 4 8 8 8`, produced by the same function the loop uses.

The random number comes from `awk`, and POSIX.1-2024 `awk` is precise about its limits.
`srand(expr)` sets the seed, "or use the seconds since the Epoch if expr is omitted", and "If srand is then called with the same seed value, the sequence of pseudo-random numbers shall be repeated".
The initial seed is unspecified if `rand` is called without `srand`, and the behavior is unspecified for a seed outside 0 through 2147483647.
Two consequences drive the code: each client must seed from something that differs per process (the lab mixes the process ID, the time, and the attempt number, reduced modulo 2147483647), because two containers that start in the same second and seed with the time alone draw identical "random" delays, and the seed must stay inside the specified range.
The sum is computed in awk, in double precision, not in shell arithmetic: mksh's arithmetic is 32-bit signed by design, so today's epoch second (about 1.8e9) plus a process ID above about 44000 times 7919 wraps negative, a negative seed is outside the POSIX range, and Debian 13's arm64 mawk then drew the same delay (7) for all 40 attempts of the lab's jitter test once the matrix container's PIDs had grown that large (measured, 2026-12-06); the test "the jitter seed stays inside 0..2147483647 for a large PID" pins it with PIDs 50000 and 4194304, and the shell form fails for every shell with 32-bit arithmetic no later than 2038, when the epoch second alone passes 2^31 - 1.
The lab test `two clients seeded alike draw the same jitter` asserts the POSIX repeat guarantee in every awk installed, with one measured exception: a mawk built to draw from `arc4random` (`random-funcs: arc4random_stir/arc4random` in `mawk -W version`, as in Ubuntu 24.04's 1.3.4 20240123) ignores the seed, so two clients seeded alike differ there, and the test asserts that instead (CI-host replica, 2026-12; mawk `CHANGES` 20240716 and Debian #1075717 made `arc4random` opt-in).

### Staying killable: background sleep and `wait`

POSIX.1-2024 XCU 2.12: "When a signal for which a trap has been set is received while the shell is waiting for the completion of a utility executing a foreground command, the trap associated with that signal shall not be executed until after the foreground command has completed."
In the same section: "When the shell is waiting, by means of the wait utility, for asynchronous commands to complete, the reception of a signal for which a trap has been set shall cause the wait utility to return immediately with an exit status >128, immediately after which the trap associated with that signal shall be taken."

So `trap '...' TERM; while :; do sleep 30; done` ignores a `SIGTERM` for up to 30 s, and `sleep 30 & wait "$!"` does not.
The lab's `naive-wait.sh` is the first form (with `/bin/sleep 6`) and the test measures that the process exits at least 3 s after the signal; `wait-for.sh` is the second form, and its test measures an exit within 8 s with a 20 s sleep in flight.
The trap handler kills the background sleeper before it exits, so no orphan `sleep` remains.

The signal then has to reach the loop at all.
A container's `ENTRYPOINT` shell is usually PID 1, whose signal treatment differs from other processes; that mechanism, and why the final `exec` matters for it, belong to [[PID-1-and-Signal-Forwarding]] and [[Entrypoint-Script-Patterns]].
A PID 1 shell without a `TERM` trap never sees the signal: "Only signals for which the "init" process has established a signal handler can be sent to the "init" process by other members of the PID namespace", and the same holds for signals from an ancestor namespace except `SIGKILL` and `SIGSTOP` ([pid_namespaces(7)](https://man7.org/linux/man-pages/man7/pid_namespaces.7.html)); in the shell matrix's Debian image, `docker kill -s TERM` left an untrapped `sh -c 'sleep 30 & wait'` running as PID 1.
The sibling note owns the details.

### Bounding with `timeout`

POSIX.1-2024 added `timeout` (`timeout [-fp] [-k time] [-s signal_name] duration utility [argument...]`).
Its exit status is 124 when the limit was reached, 125 for an error in `timeout` itself, 126 when the utility "was found but could not be executed", and 127 when it "could not be found"; otherwise the utility's own status passes through, and if the utility died from a signal, `timeout` terminates itself with the same signal (POSIX.1-2024 `timeout`, EXIT STATUS and RATIONALE).
GNU coreutils `src/timeout.c` documents the same codes in its header comment (`EXIT_TIMEDOUT 124`, `EXIT_CANCELED 125`, `EXIT_CANNOT_INVOKE 126`, `EXIT_ENOENT 127`).
In the master source fetched for this note:

- Unless `--foreground` is given, `main` calls `setpgid (0, 0)` so `timeout` leads its own process group and can signal all descendants.
- It sets `SIGTTIN` and `SIGTTOU` to `SIG_IGN` so a background child that reads the terminal cannot stop it.
- After the wait loop, a child killed by `SIGKILL` after a time-out reports `sig + 128` (137) and sets `preserve_status`, so the caller can tell a forced kill from a clean timeout (`if (timed_out && sig == SIGKILL) preserve_status = true`).
- `if (timed_out && !preserve_status) status = EXIT_TIMEDOUT;` is the line that produces 124.

Two consequences matter for waiting.
First, `timeout 5 bash -c ': </dev/tcp/db/5432'` is the standard way to put a hard bound on a `/dev/tcp` attempt.
Second, `wait-for-it.sh` uses `timeout` around a copy of itself (`timeout ... $0 --child ...`) and installs `trap "kill -INT -$WAITFORIT_PID" INT` to forward `Ctrl-C` to the process group, which is the workaround that exists because the inner loop has no per-attempt bound.
`wait-for-it.sh` also contains a branch for BusyBox `timeout` ("Check if busybox timeout uses -t flag ... recent Alpine versions don't support -t anymore"), which is evidence that `timeout` options are not uniform across BusyBox builds.
On macOS 27.3, `/usr/bin/timeout` exists, prints a usage line with `-f -k -p -s -v`, and `/usr/bin/timeout 1 /bin/sleep 3` exited 124 in the measurement for this note.

### Handing over: `exec`

After a successful wait the entrypoint replaces itself with the application: `exec "$@"`.
The lab's `entrypoint.sh` sources `wait-for.sh` as a library, calls `wait_for_main ... || exit "$?"`, and then runs `exec "$@"`.
The test starts the entrypoint in the background, records `$!`, and asserts that the application's own `$$` equals that PID, which can hold only if `exec` kept the process.
Without `exec` the shell stays between the supervisor and the application, which is the signal-forwarding failure described in [[PID-1-and-Signal-Forwarding]].

The fail-closed half matters as much.
`eficode/wait-for` prints "Operation timed out" and exits 1 on timeout, and runs `exec "$@"` only after a successful probe.
`vishnubob/wait-for-it` does the opposite by default.
Its tail refuses to run the command ("strict mode, refusing to execute subprocess") only when the wait failed and `WAITFORIT_STRICT` is 1, and otherwise ends in `exec` of the command line.
Without `-s` or `--strict` the command therefore runs even though the wait timed out.
The lab's `entrypoint.sh` test `does not start the application when the dependency never becomes ready` asserts exit 124 and that the application's marker file is absent.

### What the orchestrators already provide

- Docker Compose: "Compose does not wait until a container is 'ready', only until it's running", so plain `depends_on` orders creation only.
  `condition: service_healthy` waits for the dependency's `healthcheck` to pass, `service_started` asks only that the dependency has started and is the equivalent of the short `depends_on` syntax (Compose Specification, `depends_on`), and `service_completed_successfully` waits for a one-shot job to exit 0 (Compose startup-order documentation).
  The documented example uses `interval: 10s`, `retries: 5`, `start_period: 30s`, `timeout: 10s` with `pg_isready`.
  `docker compose up --wait` "exits once the services are running or healthy", and `--wait-timeout` caps it in seconds (`docker compose up` reference).
- Kubernetes init containers run to completion, sequentially, before the app containers start: "Each init container must complete successfully before the next one starts", and a failing init container is restarted by the kubelet until it succeeds, or the Pod fails under `restartPolicy: Never` (Kubernetes init-containers documentation).
  Application containers restart with "an exponential backoff delay (10s, 20s, 40s, ...) that is capped at 300 seconds (5 minutes)", reset after 10 minutes of running (Pod lifecycle documentation); the alpha feature gate `ReduceDefaultCrashLoopBackOffDecay` (Kubernetes v1.33, disabled by default) lowers this to 1 s doubling to 60 s (as of 2026-11).
  The detailed Kubernetes wiring is in [[Probes-and-Init-Containers]], and `kubectl wait` is in [[kubectl-and-jq]].

A wait script is still needed when the orchestrator cannot see the dependency (an external database, a cloud API, a service that starts after yours in CI), or when your entrypoint must hold the process until a precondition is true.

### Waiting for your own children

A different meaning of "wait for a dependency" is `wait` on background jobs.
POSIX `wait` with no operand "shall wait until all process IDs known to the invoking shell have terminated and exit with a zero exit status", and `pid` operands that are not known are treated "as if they were known process IDs that exited with exit status 127" (POSIX.1-2024 `wait`).
That is the subject of [[Background-Jobs-and-wait]] and [[wait-n-and-wait-p]]; here `wait` is only the primitive that makes the sleep interruptible.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| POSIX `sleep` operand | integer seconds; time requests up to 2147483647 s required | POSIX.1-2024 `sleep` (OPERANDS, RATIONALE) |
| `timeout` exit codes | 124 limit reached, 125 internal error, 126 cannot execute, 127 not found | POSIX.1-2024 `timeout`; coreutils `timeout.c` header comment |
| `timeout` after forced SIGKILL | 137 (`sig + 128`) | coreutils `timeout.c` (`status = sig + 128`), master as fetched 2026-11 |
| Linux connect timeout, `tcp_syn_retries` default 6 | last retransmission after 67 s, final timeout after 131 s | kernel `ip-sysctl` documentation, as of 2026-11 |
| Listen queue cap | `somaxconn`, default 4096 since Linux 5.4 (128 before); larger backlogs are silently capped | listen(2) man page; `ip-sysctl` documentation |
| `curl --retry` delay | first retry after 1 s, then doubling to a 10 minute ceiling; `--retry-delay` disables it | curl manual, fetched 2026-11 |
| `curl` retries ECONNREFUSED | only with `--retry-connrefused` | curl manual, fetched 2026-11 |
| Kubernetes restart backoff | 10 s, 20 s, 40 s ... capped at 300 s; reset after 10 min of running (1 s to 60 s with the alpha `ReduceDefaultCrashLoopBackOffDecay` gate) | Pod lifecycle documentation, fetched 2026-11 |
| `wait-for-it.sh` defaults | timeout 15 s, probe every 1 s, non-strict | `wait-for-it.sh` source, master as fetched 2026-11 |
| eficode `wait-for` defaults | timeout 15 s, `nc -w 1 -z` per attempt, `sleep 1` | `wait-for` source, master as fetched 2026-11 |
| Compose healthcheck example | interval 10 s, retries 5, start_period 30 s, timeout 10 s | Compose startup-order documentation |
| Full jitter effect | with 100 contending clients, call count reduced by more than half versus fixed backoff | AWS Architecture Blog, "Exponential Backoff And Jitter" |
| Lab: refuse, open, ready on one port | refused at 0 s, open after 3 s, `loading` until 4 s, `ready` after | lab tests 1 and 3, dash on macOS 27.3 arm64, 2026-11-29 |
| Lab: `wait-for.sh` timeout run | exit 124 after 2 s of budget; clipped run finished within 6 s with `-i 10` | lab tests 5 and 6, same machine |
| Lab: TERM during a 20 s background sleep | exit 143 within 8 s (the whole test took 132 ms) | lab test 12, same machine |
| Lab: TERM during a 6 s foreground sleep | handler ran at least 3 s later (the whole test took 6028 ms on 2026-11-29 and 6038 ms on 2026-12-06) | lab test 13, same machine |
| macOS connect to a bound, non-listening socket | `connect` failed with "Operation timed out" after 7.8 s, not `ECONNREFUSED` (one run, a Perl probe) | measured for this note, macOS 27.3, 2026-11-28; the lab avoids it by releasing the port before rebinding |

## Portability

| Shell or utility | `/dev/tcp/host/port` | `wait-for.sh` schedule and loop |
|---|---|---|
| POSIX sh | not specified (redirection to a pathname) | uses only `until`-style loops, `test`, `case`, `$((...))`, `trap`, `wait`, and `awk` (POSIX.1-2024 XCU 2.9.4.6, 2.12) |
| macOS bash 3.2.57 (`/bin/bash`) | works: `exec 3<>/dev/tcp/127.0.0.1/1` fails with `connect: Connection refused` | `-S 6 -i 1 -m 8 -b` printed `1 2 4 8 8 8` (also as `/bin/sh`) |
| bash 5.3.15 | works, same refusal message | same schedule output |
| zsh 5.9 native | no: `no such file or directory: /dev/tcp/127.0.0.1/1` | same schedule output |
| zsh 5.9 `--emulate sh` | no: fails against an open port too (`no such file or directory`, Debian and Alpine images) | `-S 4 -i 2 -b -m 5` printed `2 4 5 5`; the two schedule lines below matched in both images |
| dash (Homebrew 0.5.13.5; Debian 0.5.12) | no: `cannot create /dev/tcp/127.0.0.1/1: Directory nonexistent`, also against an open port on Debian | full lab: 17 of 17 tests passed (the captured run); schedule lines matched on Debian |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | works: the failure text is `cannot create [Connection refused]`, and an open port succeeded | same schedule output |
| ksh93u+m 1.0.10 (Debian) | works: an open port succeeded, a closed one fails with `cannot create [Connection refused]` | `1 2 4 8 8 8` and `5 5 5` |
| yash 2.58.1 (Alpine) | works ("socket redirection", also under `-o posix`); a closed port fails with `Connection refused` | `1 2 4 8 8 8` and `5 5 5` |
| mksh R59, posh 0.14.1, BusyBox ash 1.37.0 | no: fails against an open port (`No such file or directory`, `nonexistent directory`) | `1 2 4 8 8 8` and `5 5 5` in each |

| Utility | Behavior used | Evidence |
|---|---|---|
| `sleep` | POSIX: integer only; macOS accepts `0.2` (exit 0) and rejects `1x` with "invalid time interval"; GNU coreutils 9.7 and BusyBox 1.37.0 accept `0.2` | POSIX.1-2024 `sleep`; measured on macOS 27.3 and in the Debian and Alpine images |
| `timeout` | in POSIX.1-2024; GNU coreutils source fetched; macOS 27.3 ships `/usr/bin/timeout` (exit 124 on limit); BusyBox options vary per `wait-for-it.sh` comment, and BusyBox 1.37.0 prints `timeout [-s SIG] [-k KILL_SECS] SECS PROG ARGS` (no `-t`) | POSIX.1-2024 `timeout`; `timeout.c`; measured; `wait-for-it.sh` |
| `date +%s` | not in POSIX.1-2024 `date`; used by `wait-for-it.sh` and eficode `wait-for`; works on macOS 27.3 | `date` page; scripts; measured |
| `nc -z -w` | defined by the OpenBSD page; macOS `nc -z -w 1` reached an open loopback port ("succeeded!", exit 0); Alpine's BusyBox 1.37.0 `nc` lists `-z` and `-w`, while Debian's BusyBox 1.37.0 build rejects `-z` ("invalid option") and the Debian image installs `netcat-openbsd` for `nc` | OpenBSD `nc(1)`; measured in the images |
| `awk` with `srand(seed)` | repeat guarantee is POSIX; the lab loops over every awk installed (macOS: the one true awk 20200816); `srand(42)` repeated its first draw in mawk, gawk, original-awk, and BusyBox awk, but not in Ubuntu 24.04's `arc4random` mawk | POSIX.1-2024 `awk`; lab test 11; measured in the Debian and Alpine images and the CI-host replica |
| `curl` flags | `--retry`, `--retry-connrefused`, `--max-time`, `-f` as documented; the manual fetched is current, so flag availability by older versions is not claimed | curl manual |

## Worked example

The [lab](../labs/19-waiting-for-dependencies/) has a C helper `svc.c` that plays the dependency (it refuses, then listens, then answers `LOADING`, then `READY`, or listens and never accepts), the retry loop `wait-for.sh`, the anti-pattern `naive-wait.sh`, the entrypoint `entrypoint.sh`, and the `/dev/tcp` probe `devtcp-probe.sh`, with bats tests in `waiting-for-dependencies.bats`.

The entrypoint, verbatim from the lab:

```sh
#!/bin/sh
# entrypoint.sh APP [ARG...] - wait for a dependency, then become the application.
# environment: SVC (the svc helper), DEP_PORT (loopback port), DEP_TIMEOUT (seconds, default 20)
if [ "$#" -eq 0 ]; then
  echo 'usage: entrypoint.sh APP [ARG...]' >&2
  exit 2
fi
WAIT_FOR_LIB=1
# shellcheck source=SCRIPTDIR/wait-for.sh
. "${0%/*}/wait-for.sh"
wait_for_main -t "${DEP_TIMEOUT:-20}" -i 1 -- "$SVC" probe app 127.0.0.1 "$DEP_PORT" 1000 || exit "$?"
exec "$@"
```

The core of `wait-for.sh` (simplified excerpt: usage parsing, the `-S` dry run, and logging are omitted):

```sh
trap 'wait_for_stop 143' TERM
trap 'wait_for_stop 130' INT
wf_start=$(date +%s)
wf_deadline=$((wf_start + wf_total))
wf_attempt=0
while :; do
  wf_attempt=$((wf_attempt + 1))
  if "$@" </dev/null >/dev/null 2>&1; then
    return 0
  else
    wf_status=$?
  fi
  wf_now=$(date +%s)
  wf_left=$((wf_deadline - wf_now))
  if [ "$wf_left" -le 0 ]; then
    return 124
  fi
  wf_pause=$(wait_for_delay "$wf_attempt" "$(wait_for_seed "$wf_attempt")")
  [ "$wf_pause" -le "$wf_left" ] || wf_pause=$wf_left
  if [ "$wf_pause" -gt 0 ]; then
    sleep "$wf_pause" &
    wf_sleeper=$!
    wait "$wf_sleeper"
    wf_sleeper=
  fi
done
```

The one captured run of the whole lab, `LAB_SHELL=dash bats --tap -T waiting-for-dependencies.bats` on macOS 27.3 arm64, 2026-12-06:

```text
1..17
ok 1 a port nobody listens on is refused immediately, then opens when the service binds in 3115ms
ok 2 an open port is not a ready service: a listener that never accepts still completes the handshake in 709ms
ok 3 a service that listens early answers loading, then ready: the protocol check lags the port check in 4058ms
ok 4 wait-for.sh returns 0 after a late dependency starts listening, having failed at least once in 3435ms
ok 5 wait-for.sh gives up with status 124 at the deadline and reports the attempts in 2144ms
ok 6 wait-for.sh clips the last sleep to the remaining budget instead of overshooting the deadline in 2113ms
ok 7 wait-for.sh waits for a file that appears later, the check is any command in 2087ms
ok 8 wait-for.sh rejects bad usage with status 2 and -q silences progress in 47ms
ok 9 backoff doubles to the cap and fixed delays stay fixed; the cap applies only with -b in 255ms
ok 10 full jitter draws whole seconds inside [0, delay] and is not constant in 981ms
ok 11 two clients seeded alike draw the same jitter, in every awk installed here except an arc4random mawk in 114ms
ok 12 a trapped TERM ends the backgrounded sleep at once and exits 143 in 130ms
ok 13 a trap with a foreground sleep is deferred until the sleep ends (POSIX.1-2024 XCU 2.12) in 6038ms
ok 14 entrypoint.sh waits for readiness, then execs the application in the same process in 3323ms
ok 15 entrypoint.sh does not start the application when the dependency never becomes ready in 2232ms
ok 16 /dev/tcp is a bash, ksh93, and yash feature: elsewhere the redirection fails even against an open port in 3177ms
ok 17 the jitter seed stays inside 0..2147483647 for a large PID, even in a shell with 32-bit arithmetic in 103ms
```

The progress lines the loop writes to standard error, from an ad hoc run of the same script under dash against a service that listens after 3 s (the lab asserts only that `attempt 1 failed (status 1)` and `ready after ` appear; the times vary per run):

```text
wait-for: attempt 1 failed (status 1), retrying in 1s
wait-for: attempt 2 failed (status 1), retrying in 1s
wait-for: attempt 3 failed (status 1), retrying in 1s
wait-for: ready after 3s and 4 attempt(s)
```

The schedule dry run, which the lab asserts exactly:

```text
$ wait-for.sh -S 6 -i 1 -m 8 -b
1 2 4 8 8 8
$ wait-for.sh -S 3 -i 5 -m 3
5 5 5
```

## Pitfalls

> [!warning] An open port is not a ready service
> Trigger: the probe is `nc -z` or `/dev/tcp`, and the service listens before it can serve.
> Symptom: the entrypoint proceeds, the first real request fails with a reset, an empty reply, or "starting up", and the container crash-loops at random.
> Cause: the kernel completes the handshake for connections in the listen queue before any `accept(2)` (listen(2) man page); the lab's `mute` listener shows `open` and then `silent`, and the slow listener shows `open` and then `loading`.
> Fix: probe the protocol (`svc probe app`, `curl -f`, `pg_isready`), or have the service open its port only when ready.

> [!warning] `wait-for-it.sh` runs your command after a timeout
> Trigger: `./wait-for-it.sh db:5432 -t 30 -- ./app` with the default options.
> Symptom: after 30 s of failed probes the script prints "timeout occurred" and still starts `./app`.
> Cause: in the fetched source, the `exec` of the command line is skipped only when the result is non-zero and `WAITFORIT_STRICT` is 1, which `-s` or `--strict` sets.
> Fix: pass `-s`, or use a loop that exits non-zero without running the application, as the lab's `entrypoint.sh` does.

> [!warning] A foreground `sleep` delays the signal
> Trigger: `trap 'exit 143' TERM; until PROBE; do sleep 30; done` as the entrypoint.
> Symptom: `docker stop` waits for its grace period and then kills the container; the shutdown log never appears.
> Cause: POSIX.1-2024 XCU 2.12 defers the trap until the foreground command completes.
> Fix: `sleep N & wait "$!"` with a trap that kills the sleeper, as `wait-for.sh` does; the lab shows the foreground form taking at least 3 s of a 6 s sleep to react.

> [!warning] A probe attempt that can block forever
> Trigger: a bare `/dev/tcp` redirection against a host that drops packets (a misconfigured security group, a dead route).
> Symptom: the loop stops iterating, the deadline passes unnoticed, and the container hangs in "starting".
> Cause: a blocking `connect(2)` is bounded only by the kernel (131 s by default on Linux with `tcp_syn_retries` 6, per the `ip-sysctl` documentation), which is longer than most budgets.
> Fix: bound each attempt (`nc -w 1`, `curl --connect-timeout 1 --max-time 2`, or `timeout 2 ...`) and keep the whole wait under a deadline.

> [!warning] Jitter seeded with the clock
> Trigger: `awk 'BEGIN { srand(); ... rand() ... }'` in each of many containers that start in the same second.
> Symptom: the "jittered" delays are identical across the fleet and the thundering herd returns.
> Cause: `srand()` with no argument uses "the seconds since the Epoch" and the same seed repeats the same sequence (POSIX.1-2024 `awk`).
> Fix: seed from something per process and per attempt (the lab uses time, process ID, and attempt number, modulo 2147483647), or use a source of per-instance randomness.

> [!warning] `curl --retry` does not retry a refused connection
> Trigger: `curl --retry 10 http://db:8080/health` while the service is not yet listening.
> Symptom: curl fails immediately with exit code 7 instead of retrying.
> Cause: "Normally, a refused connection is not considered a transient error", and `--retry-max-time` does not stop a transfer already in progress (curl manual).
> Fix: add `--retry-connrefused`, pair it with `--max-time` for each attempt and `--retry-max-time` for the whole, and add `-f` so a 503 counts as a failure.

> [!warning] `depends_on` without a condition only orders creation
> Trigger: `depends_on: [db]` and an application that connects at startup.
> Symptom: "connection refused" in the first seconds, and a crash if the application does not retry.
> Cause: "On startup, Compose does not wait until a container is 'ready', only until it's running" (Compose documentation).
> Fix: `condition: service_healthy` with a real `healthcheck`, and keep the application able to retry.

> [!warning] A resolved name is not a ready service
> Trigger: an init container whose loop is `nslookup myservice`.
> Symptom: the application container starts as soon as DNS answers, and still cannot reach the service.
> Cause: the check exercises name resolution only; the Kubernetes documentation example does exactly this and says nothing more.
> Fix: probe the port or the protocol in the init container, and keep the application able to retry.

> [!warning] Wall-clock deadlines and `date +%s`
> Trigger: a deadline computed from `date +%s` on a host whose clock is stepped.
> Symptom: the wait ends early or runs long by the size of the step.
> Cause: `date +%s` reads the wall clock and is a non-POSIX extension; a step of the clock moves `deadline - now` with it.
> Fix: bound the wait externally with `timeout`, or count attempts of a bounded probe; the lab uses `date +%s` for portability across the matrix, so treat that as the trade-off it is.

> [!warning] Waiting once at startup is not resilience
> Trigger: the dependency restarts after the application is already running.
> Symptom: the entrypoint wait passed hours ago, and now every request fails until a human restarts the container.
> Cause: a startup wait covers only the start; the dependency can disappear at any later time.
> Fix: make the client reconnect with its own capped backoff and jitter, and let the orchestrator's restart policy (for Kubernetes, the 10 s to 300 s backoff) handle the failure it cannot.

## Security and robustness

- Treat host and port as data.
  `HOST` and `PORT` that come from the environment or from a template reach `nc`, `curl`, or a `/dev/tcp/$host/$port` path.
  A value starting with `-` is an option to `nc` and `curl`; pass `--` where the tool supports it, and validate the port with `case $port in ''|*[!0-9]*) exit 2 ;; esac`.
  A path built from untrusted input in a redirection connects to whatever host it names, which is a request-forgery primitive in a privileged container.
- Never put credentials in the probe's argument list: they appear in `ps` and in `set -x` logs.
  Use `PGPASSFILE`, a `curl --config` file with restrictive permissions, or an unauthenticated health path.
- Do not run `eval` on a configured check string.
  Pass the check as separate argv words, as `wait-for.sh -- CHECK [ARG...]` does with `"$@"`.
- Fail closed.
  A timeout is exit 124 and the application does not start; the `-s` default of `wait-for-it.sh` is the opposite stance.
- Bound everything: each attempt (`nc -w`, `curl --max-time`, `timeout`), the number or duration of attempts, and the maximum delay.
  An unbounded wait turns a dependency outage into a hung deployment that no alert catches, because the process is healthy.
- Close the probe's stdin (`</dev/null`) and discard its output, as the lab loop does, so a probe that reads a terminal or prints secrets cannot affect the loop; log only your own one-line status.
- A health endpoint is an attack surface of its own: keep it on an internal interface and make it cheap, because many clients will poll it during a restart.
- Handle `SIGTERM` and `SIGINT` in the wait (exit 143 and 130, kill the sleeper), and `exec` the application so the supervisor's signals reach it.

## The principal's view

The decision is not "which wait script" but where readiness is enforced, because three layers can do it and they fail differently.

1. The orchestrator layer (Compose `service_healthy`, Kubernetes readiness probes and init containers) is the right owner of ordering when the dependency lives in the same deployment, because it sees the real health state, restarts correctly, and costs no code in the image.
2. The entrypoint layer is a script like this one: it gives a clear failure ("db not ready after 60 s") and a clean exit status, which is valuable in CI, in `docker run` on a laptop, and for dependencies the orchestrator cannot see.
   Its downside is that it adds startup latency and a second place to configure timeouts, and it duplicates the health check.
3. The application layer (a client that connects lazily, retries with capped exponential backoff and jitter, and surfaces "not ready" on its own readiness endpoint) is the only layer that survives a dependency restart.

The staff-level position: put the retry in the application, put ordering in the orchestrator, and keep the entrypoint wait small, bounded, fail-closed, and only for the cases above.
A wait script that becomes long, grows protocols, or needs structured timeouts belongs in a small compiled or Python tool with real libraries (a driver's own connect-with-retry), because shell makes per-attempt deadlines, clean cancellation, and jitter a matter of discipline rather than a property of the language.
Use a standard tool (`wait-for-it.sh` in strict mode, eficode `wait-for`, or the orchestrator feature) before writing your own, and when you do write one, give it a hard deadline, a fail-closed exit, a bounded probe, a killable sleep, and an `exec`.

## Interview questions

> [!question] L5: Why does `depends_on: [db]` not stop your application from failing at startup?
>
> > [!success]- Answer
> > Plain `depends_on` orders container creation and start, and Compose "does not wait until a container is 'ready', only until it's running".
> > A database process that is running may still be initializing and refusing connections.
> > Use `condition: service_healthy` with a `healthcheck`, and let the application retry.
> >
> > Follow-up: What does `docker compose up --wait` add, and what does `--wait-timeout` bound?

> [!question] L5: Why is `nc -z host 5432` a weak readiness check?
>
> > [!success]- Answer
> > It proves a TCP handshake completed, which the kernel does from the listen queue before any process calls `accept(2)`.
> > A server that is still loading can have an open port.
> > Use a protocol-level probe (`pg_isready`, an HTTP health path with `curl -f`), and add `-w` so a single attempt cannot hang.
> >
> > Follow-up: What does `-w 1` change about the loop's total time?

> [!question] L5: Predict the output of `wait-for.sh -S 6 -i 1 -m 8 -b` and of `wait-for.sh -S 3 -i 5 -m 3`.
>
> > [!success]- Answer
> > The first prints `1 2 4 8 8 8`: with `-b` the delay doubles each failed attempt and stops at the cap 8.
> > The second prints `5 5 5`: without `-b` the delay stays at the base interval, and `-m` applies only to backoff.
> > The lab asserts both lines.
> >
> > Follow-up: What would `-S 2 -i 40 -m 10 -b` print, and why?

> [!question] L6: Debug this entrypoint, which starts the application even though the database never came up.
>
> ```sh
> #!/bin/sh
> ./wait-for-it.sh db:5432 -t 30
> exec "$@"
> ```
>
> > [!success]- Answer
> > Called without a trailing command, `wait-for-it.sh` ends in `exit $WAITFORIT_RESULT`, so it does exit non-zero after the timeout.
> > The entrypoint ignores that status: it has no `set -e` and no `||`, so `exec "$@"` runs regardless.
> > Fix: `./wait-for-it.sh -t 30 db:5432 || exit 1`.
> > If you instead pass the command (`./wait-for-it.sh db:5432 -t 30 -- "$@"`), the default is non-strict and the command still runs after a timeout, so add `-s`.
> > Also remember `wait-for-it.sh` starts with `#!/usr/bin/env bash`, so an image without bash fails before any waiting.
> >
> > Follow-up: What does the exit status 124 from `timeout` tell the supervisor that a plain `exit 1` does not?

> [!question] L6: Why does `sleep 30 & wait "$!"` make a loop stop faster than `sleep 30` on `SIGTERM`?
>
> > [!success]- Answer
> > POSIX.1-2024 XCU 2.12 defers a trap until a foreground command finishes, so the foreground `sleep` holds the shell for its full duration.
> > A trap during `wait` makes `wait` return immediately with a status above 128, and the trap runs next.
> > The handler must also kill the background `sleep`, or an orphan remains.
> >
> > Follow-up: What status does `wait` return in ksh93 when it is interrupted, and does that matter here?

> [!question] L6: What do you change when a fleet of 200 containers retries the database every second after it restarts and keeps knocking it over?
>
> > [!success]- Answer
> > Use capped exponential backoff with jitter, so retries spread out and slow down; the AWS Architecture Blog shows plain backoff still clusters and full jitter cut call volume by more than half in a 100-client simulation.
> > Seed the random source per process, because identical seeds produce identical delays.
> > Cap the delay and keep a hard deadline.
> >
> > Follow-up: Why would you also want the client library to reconnect after startup?

> [!question] L7: Design the startup contract for a service with three dependencies, one internal, one external, one that may be slow.
>
> > [!success]- Answer
> > Internal: orchestrator ordering on a real health signal, plus a client that reconnects.
> > External: an entrypoint wait with a per-attempt bound, a total deadline, fail-closed exit, and a readiness endpoint that reports the dependency state so the orchestrator withholds traffic.
> > Slow: a startup probe or `start_period`, not a longer shell loop, so a slow start is not mistaken for failure.
> > Document the budgets so they nest: attempt timeout, loop deadline, and orchestrator grace.
> >
> > Follow-up: What happens to the three budgets when the orchestrator's restart backoff reaches 300 s?

> [!question] L7: When would you replace this shell loop with something else?
>
> > [!success]- Answer
> > When per-attempt deadlines, structured logging, TLS, authentication, or cancellation matter more than a few lines of code.
> > Use the driver's connect-with-retry, a small compiled helper, or the orchestrator's mechanism.
> > The shell version stays correct for a bounded TCP or file check, and becomes fragile once it parses protocols.
> >
> > Follow-up: Which failure modes of the shell loop would a compiled helper remove, and which would it keep?

> [!question] L7: Why does a passing readiness wait still lead to "starting up" errors on the first queries, and what are your options?
>
> > [!success]- Answer
> > The probe checks the port stage while the service becomes ready at the protocol or semantic stage; the lab's `loading` response before `ready` is the same gap.
> > Options: probe at the protocol level, make the service open its port only when ready, publish a readiness endpoint, or make the client tolerate "starting up" with retries.
> > The last option is mandatory anyway, because the dependency can restart after your wait has passed.
> >
> > Follow-up: Why is a wait for a "database ready" marker file written by the database's own init script better than a port probe, and what is its weakness?

> [!question] L7: Why does a script that waits with `until [ -S /run/app.sock ]; do sleep 1; done` sometimes get `ECONNREFUSED` on its first connect?
>
> > [!success]- Answer
> > The socket file exists once the daemon calls `bind(2)`, which can precede `listen(2)`, and a stale socket file from a previous run also satisfies `-S`.
> > `test -S` checks a directory entry (POSIX.1-2024 `test`), not that a process is listening.
> > Probe with a real connect (a client that exits 0 on success), or have the daemon create the file after `listen(2)`.
> >
> > Follow-up: How would you detect the stale-file case without trying to connect?

## Related

Prerequisites: [[Entrypoint-Script-Patterns]]

Next: [[kubectl-and-jq]]

See also: [[Probes-and-Init-Containers]], [[PID-1-and-Signal-Forwarding]], [[Dockerfile-Shell-and-Exec-Form]], [[Retries-Backoff-and-Jitter]], [[Timeouts-in-Scripts]], [[timeout]], [[Traps-and-EXIT]], [[Deferred-Traps-and-Signal-Safety]], [[Background-Jobs-and-wait]], [[wait-n-and-wait-p]], [[netcat-and-socat]], [[HTTP-Retries-and-Timeouts-with-curl]], [[Exit-Status-and-Wait-Status]], [[Ephemeral-Cloud-Development-Environments]]

## Further reading

- POSIX.1-2024 XCU 2.12 (Signals and Error Handling) and 2.9.4.6 (The until Loop): the trap-deferral rule and the loop this note builds on.
- POSIX.1-2024 `timeout`: the standard exit codes 124 to 127 and the process-group versus reaper rationale.
- POSIX.1-2024 `sleep`, `date`, `wait`, `test`, and `awk`: what is portable (integer `sleep`, `test -S`, `srand` repeatability) and what is not (`date +%s`).
- Bash Reference Manual, Redirections: the `/dev/tcp/host/port` definition and the failure rule.
- GNU coreutils `src/timeout.c`: `setpgid`, signal handling, and where status 124 and 137 come from.
- `vishnubob/wait-for-it` `wait-for-it.sh` and `eficode/wait-for`: the two widely copied implementations and their opposite fail-open and fail-closed defaults.
- Docker Compose startup-order documentation and `docker compose up` reference: `service_healthy`, `--wait`, `--wait-timeout`.
- Kubernetes init-containers and Pod lifecycle documentation: sequential init containers and the 10 s to 300 s restart backoff.
- Linux man-pages `connect(2)` and `listen(2)`, and the kernel `ip-sysctl` documentation: refusal, backlog, and the 131 s connect timeout.
- OpenBSD `nc(1)` and the curl manual: `-z`, `-w`, `--retry-connrefused`, and `--max-time`.
- AWS Architecture Blog, "Exponential Backoff And Jitter": why jitter matters and the three variants.
