---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://curl.se/docs/manpage.html"
  - "https://curl.se/docs/releases.html"
  - "https://raw.githubusercontent.com/curl/curl/master/src/tool_operate.c"
  - "https://raw.githubusercontent.com/curl/curl/master/src/tool_main.h"
  - "https://www.rfc-editor.org/rfc/rfc9110.html"
  - "https://www.rfc-editor.org/rfc/rfc8305.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/connect.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/ftruncate.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/lseek.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter/"
  - "https://stripe.com/docs/api/idempotent_requests"
  - "https://stripe.com/blog/idempotency"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/options-in-versions"
  - "https://raw.githubusercontent.com/curl/curl/master/src/config2setopts.c"
  - "https://raw.githubusercontent.com/curl/curl/master/lib/connect.h"
  - "https://raw.githubusercontent.com/curl/curl/master/lib/progress.c"
  - "https://raw.githubusercontent.com/curl/curl/master/lib/cf-socket.c"
  - "https://raw.githubusercontent.com/curl/curl/master/include/curl/curl.h"
  - "https://raw.githubusercontent.com/curl/curl/master/src/tool_cb_rea.c"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/libcurl/opts/CURLOPT_CONNECTTIMEOUT.md"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/libcurl/opts/CURLOPT_NOSIGNAL.md"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/libcurl/opts/CURLINFO_RETRY_AFTER.md"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/libcurl/opts/CURLOPT_REDIR_PROTOCOLS_STR.md"
  - "https://curl.se/docs/CVE-2009-0037.html"
  - "https://www.rfc-editor.org/rfc/rfc6555.html"
  - "https://man7.org/linux/man-pages/man5/resolv.conf.5.html"
---

# HTTP Retries and Timeouts with curl

> [!summary] Claim
> Robust HTTP automation in the shell requires segregating connection establishment limits from overall transfer boundaries, combining retry mechanisms with explicit HTTP status enforcement, and writing transfers to regular files to allow atomic file-level truncation rollback on retried requests.

Part of [Structured Data and HTTP](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `curl` provides separate timer engines for TCP/TLS handshakes (`--connect-timeout`), total execution spans (`--max-time`), throughput floor stalls (`--speed-limit`), and a CLI-level retry loop (`--retry`) that triggers only on timeouts, DNS resolution failures, FTP 4xx replies, the HTTP codes 408, 429, 500, 502, 503, 504, 522, and 524, and (only with `--retry-connrefused`) a refused connection (`man curl`, `retrycheck()` in `src/tool_operate.c`).
- Rule: Always pair `--retry` with `--retry-connrefused`, `--retry-delay`, and either `--fail` or `--fail-with-body`, directing output to a filesystem path via `-o` rather than standard output or a pipeline.
- Trap: Without `--fail` (`-f`), `curl` treats HTTP 500, 502, 503, and 504 responses as successful transfers and returns exit code 0; furthermore, retrying into a pipe (`|`) or shell redirection (`>`) concatenates the failed attempts' bodies into a corrupted payload, because `curl` truncates only an output file it opened itself with `-o` (lab test 7).
- Portability fact: The `--retry` loop is implemented entirely within the `curl` CLI tool (`src/tool_operate.c`), not within `libcurl`, meaning shell scripts calling `curl` possess built-in retry mechanics while C programs using `libcurl` must construct their own retry loop.
- When not to use it: Replace `curl` shell scripts with a compiled service or dedicated runtime when requests require non-idempotent POST mutations without server-side deduplication keys, when adaptive circuit breakers and token-bucket rate limits are needed, or when distributed context propagation headers must be coordinated across multiple service boundaries.

## Mental model

```mermaid
flowchart TD
  subgraph Invocation["Shell Invocation"]
    CLI["curl CLI Command"] --> CFG["Parse CLI Flags<br/>(--connect-timeout, --max-time, --retry)"]
  end

  subgraph ConnectionPhase["Connection Phase"]
    CFG --> DNS["DNS Lookup<br/>(getaddrinfo or AsynchDNS)"]
    DNS --> TCP["TCP 3-Way Handshake<br/>(Happy Eyeballs, IPv6 head start)"]
    TCP --> TLS["TLS / QUIC Handshake<br/>(Capped by --connect-timeout)"]
  end

  subgraph TransferPhase["Transfer Execution Phase"]
    TLS --> REQ["Send HTTP Request"]
    REQ --> TTFB["Wait for First Byte<br/>(Time to First Byte)"]
    TTFB --> BODY["Read Response Stream<br/>(Governed by --max-time and --speed-limit)"]
  end

  subgraph Evaluation["Result & Retry Evaluation (tool_operate.c)"]
    BODY --> CHECK{"Transfer Result<br/>(Exit Code & HTTP Status)"}
    CHECK -->|"OK (2xx/3xx)"| SINK{"Output Target?"}
    CHECK -->|"Transient Failure<br/>(408, 429, 500, 502-504, 522, 524, or Timeout)"| RETRY_DECISION{"Retries Remaining<br/>and Within Time Budget?"}
    CHECK -->|"Fatal Error or 4xx (Non-408/429)"| ERR["Abort with Error Code"]

    RETRY_DECISION -->|"Yes"| TRUNC{"Output Target<br/>Regular File (-o)?"}
    RETRY_DECISION -->|"No"| FAIL_CHECK{"--fail or<br/>--fail-with-body Set?"}

    TRUNC -->|"Yes (S_ISREG)"| ROLLBACK["ftruncate() to Start Offset<br/>fseek(SEEK_END)"]
    TRUNC -->|"No (stdout / FIFO)"| LEAK["Truncation Skipped (no filename or not S_ISREG)<br/>Partial Output Retained in Consumer"]

    ROLLBACK --> SLEEP["Sleep Backoff<br/>(Retry-After or RETRY_SLEEP_DEFAULT x 2^k)"]
    LEAK --> SLEEP
    SLEEP --> ConnectionPhase

    FAIL_CHECK -->|"Yes"| EXIT22["Exit Code 22<br/>(CURLE_HTTP_RETURNED_ERROR)"]
    FAIL_CHECK -->|"No"| EXIT0["Exit Code 0<br/>(Silent Failure Mask)"]

    SINK -->|"File (-o)"| SUCCESS["Atomic Output Complete"]
    SINK -->|"Pipe (|)"| CONSUMER["Consumer Receives Payload"]
  end
```

The diagram maps the physical execution path of a `curl` invocation across its connection, transfer, and retry subsystems.
The request begins in the connection phase where DNS resolution, dual-stack TCP socket racing under Happy Eyeballs, and cryptographic handshakes execute under the strict boundary of `--connect-timeout`.
Once connected, data transfer proceeds under the supervision of the overall deadline timer (`--max-time`) and the low-speed throughput monitor (`--speed-limit` and `--speed-time`).
When a transfer completes or terminates, the CLI engine (`tool_operate.c`) evaluates the exit code and HTTP response status against its transient error criteria.
If a transient failure occurs and retries remain within `--retry-max-time`, `curl` checks whether the output destination is a regular file opened via `-o`.
For regular files, `curl` invokes `ftruncate` to discard partial payload bytes before sleeping for the backoff duration; for standard output (a pipe, a terminal, or a file the shell opened with `>`), `curl` never attempts truncation, leaving the failed attempt's bytes inside the downstream stream.
Finally, if all retries are exhausted on an HTTP error code, `curl` returns exit code 22 if `--fail` was specified, or silently masks the server outage by returning exit code 0.

## How it works

### The Socket Lifecycle and Timeout Primitives

Every HTTP request initiated by `curl` traverses distinct kernel and transport phases: name resolution, socket allocation, TCP connection establishment, TLS negotiation, request transmission, and response body consumption.
Standard Unix network applications manage these transitions through non-blocking sockets and asynchronous multiplexing system calls `(POSIX.1-2024 XSH connect)`.

When `--connect-timeout <seconds>` is specified, `curl` configures `CURLOPT_CONNECTTIMEOUT_MS` in `libcurl` (`src/config2setopts.c`).
Without it, `libcurl` still applies its built-in connect timeout of 300 seconds (`DEFAULT_CONNECT_TIMEOUT` in `lib/connect.h`).
The client creates an endpoint socket using `socket(AF_INET, SOCK_STREAM, 0)` and marks the file descriptor non-blocking via `fcntl(fd, F_SETFL, O_NONBLOCK)`.
The kernel `connect(2)` call immediately returns `-1` with `errno` set to `EINPROGRESS`.
`libcurl` enters an event loop invoking `poll(2)` or `select(2)` on the descriptor, waiting for writeability `(POSIX.1-2024 XSH poll)`.
The timeout argument passed to `poll` comes from `libcurl`'s internal timer list, and the connect deadline counts the time already spent in name resolution, because the connection phase includes the DNS lookup and the TCP, TLS, or QUIC handshakes (`man curl`, `--connect-timeout`).
If the remote endpoint does not return a TCP SYN-ACK before the timer expires, `poll` returns 0, and `curl` closes the socket and aborts with exit code 28 (`CURLE_OPERATION_TIMEDOUT`).

```
                    libcurl Timeout Boundaries
  |<------------------------ --connect-timeout ----------------------->|
  |                                                                     |
  +-------------------+--------------------+----------------------------+-----------------------+
  |  DNS Resolution   | TCP SYN Handshake  | TLS 1.3 / QUIC Handshake   | HTTP Request / Body   |
  +-------------------+--------------------+----------------------------+-----------------------+
  |                                                                                             |
  |<---------------------------------------- --max-time --------------------------------------->|
                                                                        |                       |
                                                                        |<-- --speed-time ----->|
                                                                            (throughput floor)
```

Modern `curl` implementations manage connection concurrency through Happy Eyeballs; the `curl` manual cites RFC 6555 for the pacing, and RFC 8305 (Happy Eyeballs v2) refines the same idea.
When resolving hostnames with both IPv6 (AAAA) and IPv4 (A) resource records, `curl` does not serialize connection attempts.
Instead, it gives IPv6 a head start governed by `--happy-eyeballs-timeout-ms` (`libcurl` defaults to 200 milliseconds, per `man curl`; RFC 6555 recommends pacing attempts 150 to 250 ms apart, and RFC 8305 recommends a 250 ms Connection Attempt Delay), and if the IPv6 connection has not established within that window, it starts a parallel IPv4 connection attempt.
The first connection to be established is the one that is used (`man curl`); the trailing connection is closed via `close(2)`.

Name resolution itself introduces a classic Unix failure mode.
When `curl` is linked against a standard C library resolver that lacks asynchronous resolution support, calls to `getaddrinfo(3)` block synchronously in the calling thread.
Under blocking libc resolvers, an unresponsive DNS nameserver can hang the process for the resolver's own timeout (glibc `resolv.conf(5)` defaults to `timeout:5` and `attempts:2` per nameserver, so 30 seconds with three nameservers), ignoring `--connect-timeout`: the `curl` tool sets `CURLOPT_NOSIGNAL` (`src/tool_operate.c`), and with that option a standard-resolver build cannot time out during the name resolve (`CURLOPT_NOSIGNAL` documentation).
To solve this, modern distributions build `curl` with `AsynchDNS` enabled (the `Features:` line of `curl --version`), using either the threaded resolver backend, which runs `getaddrinfo(3)` on a background thread that the transfer can abandon when its timer fires, or the `c-ares` library, which resolves asynchronously inside the event loop.

### Transfer Lifespan vs Transfer Stalls

While `--connect-timeout` governs socket formation, `--max-time` (`-m`) defines the absolute upper bound for the entire transfer lifespan.
Configuring `--max-time 10` establishes an uncompromising hard ceiling: DNS lookup, TCP handshake, TLS negotiation, request emission, time to first byte (TTFB), and full payload download must all complete within 10.0 seconds.
If the transfer is reading a 500 MB database artifact over a healthy 50 MB/s connection, `--max-time 5` forcibly terminates the download at second 5 with exit code 28 (`CURLE_OPERATION_TIMEDOUT`), despite the connection operating at peak capacity.

To guard against stalled transfers without truncating large, healthy downloads, distinguished engineers configure low-speed limits instead of hard transfer deadlines:

```sh
curl --speed-limit 1024 --speed-time 15 -o artifact.tar.gz https://archive.example.org/artifact.tar.gz
```

Internally, `--speed-limit` sets `CURLOPT_LOW_SPEED_LIMIT` (bytes per second) and `--speed-time` sets `CURLOPT_LOW_SPEED_TIME` (seconds).
The check lives in `pgrs_speedcheck()` in `lib/progress.c`, which re-arms a timer so that `libcurl` checks the current transfer rate again every second.
If the throughput remains strictly below the specified byte threshold for the duration of `--speed-time` consecutive seconds, `libcurl` fails with "Operation too slow" and `CURLE_OPERATION_TIMEDOUT` (exit code 28).
Each flag supplies a default for the other: `--speed-time` alone implies a limit of 1 byte per second, and `--speed-limit` alone implies a 30 second window (`man curl`).
This cleanly differentiates a slow-draining TCP pipe, a dropped mobile carrier interface, or a dead middlebox from a large, healthy transfer.

To detect half-open TCP connections where an intermediary stateful firewall has dropped the state table entry without emitting a TCP RST, `curl` enables TCP keepalives by default (`src/config2setopts.c` sets `CURLOPT_TCP_KEEPALIVE` unless `--no-keepalive` is given) and tunes the idle time and probe interval with `--keepalive-time <seconds>` (default 60 seconds, `man curl`).
This configures `setsockopt(fd, SOL_SOCKET, SO_KEEPALIVE, &on, sizeof(on))` and sets `TCP_KEEPIDLE` and `TCP_KEEPINTVL` (`lib/cf-socket.c` falls back to `TCP_KEEPALIVE` where `TCP_KEEPIDLE` is not defined, as on macOS), forcing the kernel to transmit probe packets when the connection sits idle.

### The CLI Retry Loop Engine

A critical architectural distinction in Unix networking is that `libcurl` contains no retry loop.
The options `--retry`, `--retry-delay`, `--retry-max-time`, `--retry-connrefused`, and `--retry-all-errors` are implemented entirely within the `curl` client binary (`src/tool_operate.c`).

When a transfer finishes, the client passes the execution state to `retrycheck()` in `src/tool_operate.c`:

```c
/* Simplified excerpt from curl src/tool_operate.c */
static CURLcode retrycheck(struct OperationConfig *config,
                           struct per_transfer *per,
                           CURLcode result,
                           bool *retryp,
                           uint32_t *delayms)
{
  CURL *curl = per->curl;
  enum retryreason reason = RETRY_NO;

  if((result == CURLE_OPERATION_TIMEDOUT) ||
     (result == CURLE_COULDNT_RESOLVE_HOST) ||
     (result == CURLE_COULDNT_RESOLVE_PROXY) ||
     (result == CURLE_FTP_ACCEPT_TIMEOUT))
    reason = RETRY_TIMEOUT;
  else if(config->retry_connrefused &&
          (result == CURLE_COULDNT_CONNECT)) {
    long oserrno = 0;
    curl_easy_getinfo(curl, CURLINFO_OS_ERRNO, &oserrno);
    if(SOCKECONNREFUSED == oserrno)
      reason = RETRY_CONNREFUSED;
  }
  else if((result == CURLE_OK) ||
          (config->fail && (result == CURLE_HTTP_RETURNED_ERROR))) {
    long response = 0;
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &response);
    switch(response) {
    case 408: /* Request Timeout */
    case 429: /* Too Many Requests (RFC 6585) */
    case 500: /* Internal Server Error */
    case 502: /* Bad Gateway */
    case 503: /* Service Unavailable */
    case 504: /* Gateway Timeout */
    case 522: /* Cloudflare Connection Timed Out */
    case 524: /* Cloudflare Proxy Read Timeout */
      reason = RETRY_HTTP;
      break;
    }
  }

  if(result && !reason && config->retry_all_errors)
    reason = RETRY_ALL_ERRORS;
```

The source demonstrates several non-obvious engineering invariants:
1. By default, `--retry <n>` retries timeouts (exit code 28, plus `CURLE_FTP_ACCEPT_TIMEOUT`, exit code 12), DNS resolution failures (exit codes 5 and 6), and specific HTTP response codes (408, 429, 500, 502, 503, 504, 522, 524) on `http` and `https` URLs; the unexcerpted rest of `retrycheck()` also treats every FTP 4xx reply as transient (`man curl`, `--retry`).
It does not retry client errors such as 400, 401, 403, 404, or 405.
Lab test 3 shows two HTTP 503 replies retried into a final 200, and lab test 4 shows an HTTP 500 retried once (`%{num_retries}` is 1) even without `--fail`.
A retry first throws away the body already written, by `ftruncate(2)` on the output; before curl 8.14.0 that happened for any output, and `/dev/null` refuses it, so `curl -s --retry 1 -o /dev/null URL` against a server that answers 500 stops with 23 (`CURLE_WRITE_ERROR`, "Failed to truncate file") instead of 0; 8.14.0 truncates only regular files ("tool_operate: when retrying, only truncate regular files", RELEASE-NOTES), and test 4 asserts both sides (status 23 measured with Ubuntu 24.04's curl 8.5.0 in the CI-host replica, 2026-12).
2. A connection refused event (`ECONNREFUSED`, exit code 7) is rejected as non-transient by default.
If a backend service is restarting and its TCP port is closed, `curl --retry 5` exits immediately on the first attempt with status 7 (lab test 1: status 7 with `%{num_retries}` 0 under `--retry 2`).
Retrying on a closed port requires the explicit addition of `--retry-connrefused` (added in curl 7.52.0, `docs/options-in-versions`; lab test 2: `%{num_retries}` 2).
Even with `--retry-connrefused`, exit code 7 triggered by `EHOSTUNREACH` or `ENETUNREACH` will not retry unless `--retry-all-errors` (added in curl 7.71.0) is supplied, because `retrycheck()` compares `CURLINFO_OS_ERRNO` against `SOCKECONNREFUSED` only.
3. When sleeping between retries, `curl` computes delays in `retry_sleep()` (`src/tool_operate.c`).
Unless overridden by `--retry-delay`, `curl` initialises its sleep interval to `RETRY_SLEEP_DEFAULT` (defined as 1000L ms in `src/tool_main.h`).
On each successive attempt, it doubles the delay (1s, 2s, 4s, 8s, 16s...) up to a hard ceiling of `RETRY_SLEEP_MAX` (600,000L ms, or 10 minutes), which then stays fixed for the remaining retries (`man curl`, `--retry`).
A `--retry-delay 0` keeps this default backoff rather than disabling the sleep (`man curl`, `--retry-delay`).
4. Added in curl 7.66.0, `curl` queries `curl_easy_getinfo(curl, CURLINFO_RETRY_AFTER, &retry_after)` to inspect the `Retry-After:` response header.
If a retried HTTP response contains a valid `Retry-After:` header (RFC 9110 Section 10.2.3) expressed in either integer seconds or an IMF-fixdate HTTP timestamp (`CURLINFO_RETRY_AFTER` always returns seconds), `curl` suspends the exponential doubling algorithm and sleeps for the exact duration requested by the upstream server, even when `--retry-delay` is set.
5. The `--retry-max-time <seconds>` flag sets a wall-clock cap on the entire retry loop.
Before each new retry attempt, `curl` checks if the elapsed time since the initial attempt has exceeded `--retry-max-time`.
If the server returns a `Retry-After:` header whose delay would push execution past `--retry-max-time`, `curl` aborts immediately with a warning rather than sleeping.

### Output Rollback, Truncation, and Stream Corruption

The most dangerous pitfall in shell HTTP automation involves the interplay between `--retry` and output destinations.
When `curl` performs a request, it streams incoming response body bytes directly to its output sink as packets arrive.
If an attempt fails after receiving partial body data, retrying the transfer requires discarding the partial data from the failed attempt.

`curl` handles this inside `retrycheck()` in `src/tool_operate.c`:

```c
/* Truncation logic in curl src/tool_operate.c */
if(truncate && outs->bytes && outs->filename && outs->stream) {
  curlx_struct_stat fileinfo;
  if(!curlx_fstat(fileno(outs->stream), &fileinfo) &&
     S_ISREG(fileinfo.st_mode)) {
    fflush(outs->stream);
    if(toolx_ftruncate(fileno(outs->stream), outs->init)) {
      errorf("Failed to truncate file");
      *retryp = FALSE;
      return CURLE_WRITE_ERROR;
    }
    rc = fseek(outs->stream, 0, SEEK_END);
    outs->bytes = 0;
  }
}
```

Notice the explicit guard: `S_ISREG(fileinfo.st_mode)`.
`curl` only issues `toolx_ftruncate` (`ftruncate(2)`) if the output target is a regular file opened directly by the `curl` tool via `-o` or `--output` `(POSIX.1-2024 XSH ftruncate)`.

If the script routes output to standard output, a shell redirection operator (`>`), or a pipeline (`|`), `outs->filename` is null, so the guard fails before `fstat` is even consulted, whatever `fileno(outs->stream)` refers to (a pipe, a pseudo-terminal, or a regular file the shell opened):
1. Pipes could not be rewound or truncated anyway: `lseek(2)` on a pipe or FIFO fails with `ESPIPE` `(POSIX.1-2024 XSH lseek)`, and the result of `ftruncate(2)` on a descriptor that is neither a regular file nor a shared memory object is unspecified `(POSIX.1-2024 XSH ftruncate)`, which is why `curl` checks `S_ISREG` first; for a `>` redirection to a regular file, truncation would be possible, but `curl` does not know the file and skips it.
2. Any partial bytes written during attempt 1 remain buffered in the downstream process or file (lab test 7 shows a `>` redirected file holding `PARTIAL_HEADER_LEAK_FINAL_VALID` while `-o` holds only `FINAL_VALID`).
3. When attempt 2 succeeds, its output is appended directly to the un-truncated bytes of attempt 1.

Consider this command:

```sh
# HAZARDOUS: Pipe truncation failure
response=$(curl -s --retry 3 "https://api.example.com/data.json")
```

If attempt 1 receives an HTTP 500 error page (`{"error": "internal"}`) or half of a JSON payload before timing out, and attempt 2 returns HTTP 200 (`{"status": "ok"}`), the subshell captures the concatenation of both: `{"error": "internal"}{"status": "ok"}`.
Passing this corrupted stream to `jq` immediately crashes the parser with a syntax error.
To guarantee safety, scripts must write directly to a file via `curl -o "$tmpfile"` and only read the file after `curl` exits cleanly.

### HTTP Semantics, Idempotency, and Method Safety

Automated retries must strictly adhere to HTTP protocol semantics defined in RFC 9110 Section 9.2:

```
+--------+--------+------------+---------------------------------------------+
| Method | Safe?  | Idempotent?| Retry Recommendation                        |
+--------+--------+------------+---------------------------------------------+
| GET    | Yes    | Yes        | Safe to retry automatically                 |
| HEAD   | Yes    | Yes        | Safe to retry automatically                 |
| PUT    | No     | Yes        | Safe to retry if payload is seekable        |
| DELETE | No     | Yes        | Safe to retry (subsequent 404 is handled)   |
| POST   | No     | No         | UNSAFE: Causes duplicate resource mutations |
| PATCH  | No     | No         | UNSAFE: Non-idempotent diff applications    |
+--------+--------+------------+---------------------------------------------+
```

An HTTP method is idempotent if the side-effects of N identical requests are identical to a single request (RFC 9110 Section 9.2.2).
`GET`, `HEAD`, `PUT`, and `DELETE` are idempotent; `POST` and `PATCH` are explicitly non-idempotent.

When a client transmits an HTTP `POST` request to an un-idempotent endpoint (such as `/v1/charges`) and encounters a socket timeout (exit code 28), ambiguity is absolute.
The timeout indicates that the client did not receive a response within `--max-time`.
It does not indicate whether the server failed to receive the request, or whether the server processed the payment and the network dropped the return packet.
Blindly retrying an un-idempotent `POST` causes double-billing, duplicate record allocation, and data corruption.
Automated retries of `POST` requests are permissible only when the client supplies a persistent unique idempotency key header (for example `Idempotency-Key: <UUID>`), allowing the upstream API gateway to detect and discard replay attempts.

Furthermore, retrying uploads exposes stdin consumption hazards, but only for streamed uploads.
`-d @filename`, `--data-binary @filename`, and even `-d @-` read the whole payload into memory while `curl` parses its options, so every retry resends the same bytes: with curl 8.22.0 on macOS, `printf 'hello-body' | curl --retry 1 -d @- URL` against a server that always answers 500 sent `hello-body` on both attempts (measured with `--trace-ascii`).
The hazard is a streamed upload such as `-T -` (`--upload-file -`), where `curl` reads standard input during the transfer and the input descriptor is a non-seekable pipe.
Once read during the first attempt, a piped standard input is exhausted and cannot be rewound (a rewind that `libcurl` needs inside one transfer, for example after an authentication round trip, fails with `CURLE_SEND_FAIL_REWIND`, exit code 65).
A CLI retry is not a rewind: it starts a fresh transfer whose read callback calls `read(2)` on the same descriptor again (`src/tool_cb_rea.c`), so it gets end-of-file and uploads nothing.
Measured with curl 8.22.0 on macOS: `printf 'hello-body' | curl --retry 1 --retry-delay 0 -T - URL` against a server that read the whole chunked body and answered 500 saw `hello-body` on attempt 1 and an empty chunked body on attempt 2, and curl reported `num_retries` 1.
The retry therefore does not fail loudly; it silently replaces the payload with an empty one, and a server that accepts an empty body answers 2xx for data that was never sent.

### Status Code Suppression and Exit Code Traps

By default, `curl` evaluates success strictly at the transport and protocol framing layer.
If a web server successfully delivers an HTTP 404 Not Found, 500 Internal Server Error, or 503 Service Unavailable response, the HTTP exchange succeeded from a networking perspective.
Consequently, `curl` exits with status 0.

A shell script checking `$?` after `curl` execution will falsely conclude the operation succeeded:

```sh
# DANGEROUS: Masks server outages as success
curl --retry 3 https://api.example.com/v1/health
if [ $? -eq 0 ]; then
  echo "Service healthy" # Executes even on HTTP 500!
fi
```

To convert HTTP error responses into non-zero process exit codes, `curl` provides two flags:
1. `--fail` (`-f`): If the server returns an HTTP status code `>= 400`, `curl` fails (after any retries the transient codes above earn) and exits with status 22 (`CURLE_HTTP_RETURNED_ERROR`; lab test 5).
However, `--fail` completely suppresses the response body, discarding JSON error payloads that describe why the request failed (`man curl`: "no response body output at all").
2. `--fail-with-body`: Added in curl 7.76.0 (March 2021, `man curl`; mutually exclusive with `--fail`), this flag causes `curl` to return exit code 22 on HTTP `>= 400`, but still writes the received error response body to the output sink.
This allows shell automation to catch the failure via standard exit code handling while still logging the server error diagnostic.

## Numbers and limits

The operational boundaries, timing defaults, and implementation limits of `curl` network retries and timeouts are summarized below:

| Parameter / Limit | Exact Value | Scope | Source / Verification |
|---|---|---|---|
| Default connection timeout | 300 s (`libcurl` built-in; `--connect-timeout` unset or 0) | Connection phase | `DEFAULT_CONNECT_TIMEOUT` in `lib/connect.h`, `CURLOPT_CONNECTTIMEOUT` docs (as of 2026-11) |
| Default overall timeout (`--max-time`) | 0 (unlimited; waits indefinitely) | Entire transfer lifespan | `man curl` (as of 2026-11) |
| Initial retry backoff (`RETRY_SLEEP_DEFAULT`) | 1000 ms (1.0 second) | CLI retry engine | `src/tool_main.h:30` |
| Maximum retry backoff (`RETRY_SLEEP_MAX`) | 600,000 ms (10 minutes) | CLI retry engine | `src/tool_main.h:31` |
| Happy Eyeballs head start default | 200 ms (RFC 6555 suggests 150 to 250 ms; RFC 8305 recommends 250 ms) | Dual-stack connection race | `man curl`, `--happy-eyeballs-timeout-ms` (as of 2026-11) |
| Low speed timeout default | 0 (disabled); `--speed-limit` alone implies 30 s, `--speed-time` alone implies 1 byte/s | Throughput floor monitor | `man curl` (as of 2026-11) |
| TCP keepalive | On by default, 60 s idle and interval | Idle connection probing | `man curl`, `--keepalive-time`; `src/config2setopts.c` |
| `CURLE_COULDNT_RESOLVE_HOST` | Exit code 6 | DNS resolution failure | `include/curl/curl.h` |
| `CURLE_COULDNT_CONNECT` | Exit code 7 | TCP SYN rejected / route failure | `include/curl/curl.h` (lab test 1) |
| `CURLE_PARTIAL_FILE` | Exit code 18 | Transfer closed before Content-Length satisfied | `include/curl/curl.h` |
| `CURLE_HTTP_RETURNED_ERROR` | Exit code 22 | Triggered by `--fail` on HTTP >= 400 | `include/curl/curl.h` (lab test 5) |
| `CURLE_OPERATION_TIMEDOUT` | Exit code 28 | Triggered by `--max-time` or `--connect-timeout` | `include/curl/curl.h` (lab test 6) |
| `CURLE_SSL_CONNECT_ERROR` | Exit code 35 | TLS handshake failure | `include/curl/curl.h` |
| `CURLE_GOT_NOTHING` | Exit code 52 | Server closed connection with 0 bytes returned | `include/curl/curl.h` |
| `--retry` introduced | curl 7.12.3 (2004-12-20) | CLI feature | `docs/options-in-versions`; date from `https://curl.se/docs/releases.html` |
| `--retry-connrefused` introduced | curl 7.52.0 (2016-12-21) | CLI feature | `docs/options-in-versions`; releases page |
| `Retry-After:` support introduced | curl 7.66.0 (2019-09-11) | CLI feature | `man curl`, `--retry`; releases page |
| `--retry-all-errors` introduced | curl 7.71.0 (2020-06-24) | CLI feature | `man curl`; releases page |
| `--fail-with-body` introduced | curl 7.76.0 (2021-03-31) | CLI feature | `man curl`; releases page |
| `%{exitcode}` in `--write-out` | curl 7.75.0 (2021-02-03) | Telemetry feature | `man curl`, `--write-out`; releases page |
| Retry with a non-regular `-o` (`/dev/null`) after a body was written | exit 23 before curl 8.14.0, 0 from 8.14.0 | Tool bug fix | RELEASE-NOTES 8.14.0; lab test 4 |
| `%{num_retries}` in `--write-out` | curl 8.9.0 (2024-07-24); older curl prints "unknown --write-out variable" and nothing | Telemetry feature | `man curl`, `--write-out`; releases page; Ubuntu 24.04's curl 8.5.0 (CI-host replica) (lab tests 1, 2, 4) |
| Sub-second decimal `--retry-delay` | curl 8.16.0 (2025-09-10) | CLI feature | `man curl`, `--retry-delay`; releases page |

## Portability

The table below contrasts how shells, platforms, and utility versions handle process status capture, floating-point math for backoff jitter, pipeline error containment, and network utility flags.
The `pipefail` and floating-point cells were measured in the shell matrix (macOS host, Debian 13, Alpine 3.22) with `set -o pipefail; false | true` and `$((3/2.0))`; the signal exit offsets are matrix-confirmed too.
The worked example's lab ran under macOS `/bin/sh` (bash 3.2.57) with curl 8.22.0.
The matrix images do not ship `curl`, so there tests 1 to 8 skip with `curl is not installed here` and only test 9 runs; with curl 8.14.1 added to both images, all nine pass under every shell (2026-12-03).

| Shell / Environment | Exit Code Capture (`$?`) | Pipeline Status (`pipefail`) | Floating-Point Math for Jitter | curl CLI Availability |
|---|---|---|---|---|
| POSIX.1-2024 sh | Supported (`$?` holds 0-255) | Required (`set -o pipefail`, XCU 2.9.2 Pipelines; added in Issue 8 by Austin Group Defect 789) | Not supported (integers only) | External utility (POSIX does not specify curl) |
| macOS bash 3.2.57 | Supported | Supported (`set -o pipefail`) | Not supported (use `awk` or external tool) | Pre-installed (`/usr/bin/curl` 8.14.1 with LibreSSL 3.3.6 and SecureTransport on the measured host, as of 2026-11) |
| Current bash (5.2+) | Supported | Supported (`set -o pipefail`, `${PIPESTATUS[@]}`) | Not supported (use `awk` or `bc`) | Standard package on Linux distributions |
| zsh (native) | Supported | Supported (`set -o pipefail`, `pipestatus`) | Supported (native floating-point in `$((...))`) | Standard package on Linux and macOS |
| zsh (`--emulate sh`) | Supported | Supported (`set -o pipefail`) | Supported | Standard package |
| dash (0.5.12) | Supported | Varies by build: supported by Debian's 0.5.12-12 and upstream 0.5.13; rejected by Alpine's 0.5.12-r3 | Not supported | Standard package on Debian/Ubuntu systems |
| ksh93 (ksh93u+m) | Supported (signal exit is `256 + N`) | Supported (`set -o pipefail`) | Supported (native floating-point in `$((...))`) | Standard package |
| mksh (R59) | Supported | Supported (`set -o pipefail`) | Not supported | Packaged on Debian and Alpine |
| yash (2.58+) | Supported (signal exit is `384 + N`) | Supported (`set -o pipefail`) | Supported (`$((3/2.0))` is 1.5 in yash 2.58.1) | Standard package |
| posh (0.14.1) | Supported | Not supported | Not supported | Minimal Debian test environment |
| BusyBox ash (1.37+) | Supported | Supported (BusyBox 1.37.0 on both Alpine and Debian) | Not supported | Standard minimal container runtime |

## Worked example

The implementation below demonstrates a production-grade HTTP fetch wrapper in POSIX shell.
It is verified by the test suite in [lab](../labs/09-http-retries-and-timeouts-with-curl/).

The core probe script implements safe download mechanics, handling connection refused retries, transient status codes, silent failure prevention, and atomic file-level truncation:

```sh
#!/bin/sh
# Simplified excerpt from labs/09-http-retries-and-timeouts-with-curl/http_retry_probe.sh
set -eu

probe_safe_download() {
  url=$1
  dest=$2
  dest_dir=$(dirname "$dest")
  dest_base=$(basename "$dest")
  tmp="$dest_dir/.tmp.$$.$dest_base"

  # Plain --help lists only a few options since curl 7.73.0; --help all lists every one.
  fail_flag="-f"
  help=$(curl --help all 2>&1) || help=
  case $help in
    *--fail-with-body*) fail_flag="--fail-with-body" ;;
    *) ;;
  esac

  set +e
  curl -s -S \
    "$fail_flag" \
    --connect-timeout 2 \
    --max-time 10 \
    --retry 3 \
    --retry-connrefused \
    --retry-delay 0 \
    -o "$tmp" \
    "$url" >/dev/null 2>&1
  curl_status=$?
  set -e

  if [ "$curl_status" -eq 0 ] && [ -s "$tmp" ]; then
    mv "$tmp" "$dest"
    bytes=$(wc -c <"$dest")
    bytes=$((bytes)) # BSD wc pads the count with spaces
    printf 'download:success bytes:%s\n' "$bytes"
    return 0
  fi

  rm -f "$tmp"
  printf 'download:failed status:%d\n' "$curl_status"
  return 1
}
```

Running the Bats test harness against our native C mock server (macOS `/bin/sh`, curl 8.22.0, 2026-11) passes all nine tests; tests 1, 2, and 4 read `%{num_retries}`, so they prove the retry count and not only the exit status (on a curl older than 8.9.0, such as Ubuntu 24.04's 8.5.0, the probe counts the `Warning: Problem ... retries left.` lines curl prints once per retry instead, after checking that the variable is unknown), while test 9 runs `(exit 22)` and asserts that `$?` is captured as 22 under each shell family:

```
1..9
ok 1 curl retry: connection refused does not retry by default
ok 2 curl retry: connection refused retries when --retry-connrefused is passed
ok 3 curl retry: transient HTTP 503 is retried until 200 OK
ok 4 curl retry: HTTP 500 without -f exits 0 silently
ok 5 curl retry: HTTP 500 with -f exits 22 (CURLE_HTTP_RETURNED_ERROR)
ok 6 curl timeout: -m caps transfer duration and exits 28 (CURLE_OPERATION_TIMEDOUT)
ok 7 curl retry: stdout/pipe leaks partial data whereas -o truncates before retry
ok 8 curl safe download: atomic rename protects destination from partial writes
ok 9 shell matrix: exit status capture across shell families
```

## Pitfalls

> [!warning] The Pipe Truncation Leak (Spliced Corrupted Stream)
> Trigger: Running `curl --retry <n>` with output directed to standard output, a shell pipe (`|`), or a shell redirection (`> file`).
> Symptom: Intermediary failed attempts (such as an initial HTTP 500 error page or a half-received payload) are emitted into the stream and appended to the successful attempt, producing corrupted JSON, invalid archives, or duplicated commands when piped to interpreters.
> Fix: Always write retried transfers to a regular file using `curl -o "$tmpfile"`.
> As `retrycheck()` in `src/tool_operate.c` shows, `curl` only invokes `ftruncate(2)` to discard partial bytes when writing to a regular file it opened with `-o`; it never truncates standard output, even when the shell redirected it to a regular file (lab test 7).

> [!warning] The Silent HTTP 500 Success Trap (Exit Code 0 on Server Outage)
> Trigger: Executing `curl --retry 3 https://api.example.com` without supplying `-f` or `--fail-with-body`.
> Symptom: If all retries are exhausted and the server consistently returns HTTP 500 Internal Server Error, `curl` exits with status code 0 (lab test 4).
> Automation scripts checking `if curl ...; then` proceed as if the operation succeeded, corrupting downstream state with HTML error strings.
> Fix: Always supply `--fail-with-body` (curl 7.76.0+) or `-f` (`--fail`) on every automated API request.
> This forces `curl` to exit with status 22 (`CURLE_HTTP_RETURNED_ERROR`) when the HTTP response code is 400 or greater.

> [!warning] The Non-Idempotent POST Double-Charge
> Trigger: Configuring automated retries on an HTTP `POST` request without server-side deduplication keys.
> Symptom: A transient network timeout after the server commits a database transaction causes `curl` to issue a second `POST` request, creating duplicate database entities or double-charging credit cards.
> Real Incident: Stripe's API reference documents idempotency keys for exactly this case, a call disrupted in transit with no response, and Brandur Leach's "Designing robust and predictable APIs with idempotency" (Stripe blog, 2017-02-22) walks through why a client cannot tell a lost request from a lost response.
> Fix: Restrict automated retries to idempotent HTTP methods (`GET`, `HEAD`, `PUT`, `DELETE`).
> For `POST` mutations, generate a UUID idempotency key in the shell and pass it via `-H "Idempotency-Key: $uuid"` so the server discards duplicate requests.

> [!warning] Unbounded System Hangs on Default Timeouts
> Trigger: Invoking `curl` without `--connect-timeout`, `--max-time`, or `--speed-limit`.
> Symptom: Shell scripts or CI/CD runner pipelines stall for up to 300 seconds per attempt when connecting to blackholed IP addresses (the `libcurl` built-in connect timeout, `lib/connect.h`), and hang indefinitely when an established connection stops delivering bytes, because `--max-time` defaults to no limit.
> Fix: Establish mandatory baseline timeouts for all automated scripts: `--connect-timeout 5 --max-time 60 --speed-limit 1024 --speed-time 15`.

> [!warning] The Unjittered Thundering Herd (Deterministic Retry Storms)
> Trigger: Deploying thousands of cron jobs or container instances that execute `curl --retry 5` with default exponential backoff against an internal API.
> Symptom: Following a momentary backend outage, recovering services are immediately overwhelmed and knocked offline again by synchronized waves of retrying clients hitting the service at exactly $t = 1s, 2s, 4s, 8s$.
> Real Incident: Marc Brooker's "Exponential Backoff and Jitter" (AWS Architecture Blog, 2015-03-04) simulated many clients contending on one optimistic-concurrency row and showed that plain exponential backoff still leaves clusters of synchronized calls, while full jitter spreads them and cuts total client work.
> Fix: `curl` built-in backoff contains no jitter.
> For large-scale distributed fleets, implement custom shell loops that introduce randomized jitter (such as full jitter or decorrelated jitter calculated via `awk`) between retry intervals.

> [!warning] The Swallowed Stdin Upload Trap
> Trigger: Running `curl --retry 3 -T - https://api.example.com` where a streamed request body is piped into `curl`.
> Symptom: The first attempt consumes bytes from the standard input file descriptor; on retry, `curl` reads the same exhausted pipe again, so the retried upload sends an empty body instead of the payload and reports no error of its own (measured with curl 8.22.0 and a server that read the body before answering 500: attempt 1 carried the data, attempt 2 an empty chunked body).
> `-d @-` and `--data-binary @-` are not affected: they read standard input into memory before the first attempt, and a measured `--retry 1 -d @-` resent the full body (curl 8.22.0).
> Fix: Buffer standard input to a temporary file on disk first, then upload the seekable file via `-T "$tmpfile"`, or pass it with `--data-binary @"$tmpfile"`.

> [!warning] The Closed Port Warmup Failure
> Trigger: Invoking `curl --retry 5 http://127.0.0.1:$PORT` against a containerized service during startup before the daemon has bound its listening port.
> Symptom: The initial connection attempt fails immediately with `ECONNREFUSED` (exit code 7), and `curl` aborts without retrying (lab test 1).
> Fix: Pass `--retry-connrefused` alongside `--retry`.
> By default, `curl` treats connection refusal as an immutable fatal error rather than a transient state.

> [!warning] Capturing curl's Exit Code in a Variable Named status
> Trigger: A wrapper written for `sh` stores the result as `status=$?` and is later run by native zsh.
> Symptom: zsh makes `status` a read-only special parameter (an alias of `$?`), so the assignment aborts the function with `read-only variable: status` and the wrapper never reports curl's code; the lab's probe failed six of nine tests this way under zsh 5.9 in the Debian image (measured 2026-12-03).
> Fix: Use another name, as `http_retry_probe.sh` does with `rc=$?`.

## Security and robustness

Hardening network automation in production shell scripts requires adhering to zero-trust transport and filesystem practices:

### Protocol Restriction

`curl` follows redirects only with `-L`, and older versions permitted that redirect following across distinct protocols.
curl 5.11 through 7.19.3 followed a redirect to `file://` or `scp://` (CVE-2009-0037, arbitrary file access), and before 7.65.2 the redirect allow-list was broader than today's default of HTTP, HTTPS, FTP, and FTPS (`CURLOPT_REDIR_PROTOCOLS_STR` documentation).
If an HTTP request redirects to `file:///etc/passwd`, `dict://`, or `gopher://` on such a version, `curl` might attempt to retrieve local resources or interact with unintended internal daemons.
Always restrict permitted protocols explicitly:

```sh
curl --proto "=https" --proto-redir "=https" ...
```

### Atomic Destination Replacement

Never download directly to a production configuration or binary path.
If the transfer fails midway, the production target remains in a truncated, unparseable state.
Always write to a hidden temporary sibling file on the same filesystem (`.tmp.$$.filename`) and perform an atomic `mv(1)` once verification succeeds.
Because `rename(2)` is atomic within a single filesystem, readers never observe a partial or corrupted file `(POSIX.1-2024 XSH rename)`.

### Avoid Disabling TLS Verification

Never use `-k` or `--insecure` to bypass certificate verification errors during retries.
If an internal service uses self-signed certificates or private enterprise root CAs, pass the dedicated bundle via `--cacert /etc/ssl/certs/internal-ca.crt`.
Using `--insecure` exposes all retry traffic to trivial man-in-the-middle manipulation and credential interception.

### Bounded Buffer Command Substitutions

Avoid assigning large or untrusted HTTP response payloads directly to shell variables:

```sh
# HAZARDOUS: Buffers the whole body in memory and strips trailing newlines
payload=$(curl -s --fail-with-body https://example.com/large.json)
```

In standard shells, command substitutions buffer the entire response body in heap memory, stripping trailing newlines and threatening system memory limits.
Stream large payloads directly to temporary files or process them through streaming tools such as `jq --stream`.

## The principal's view

From the staff-plus perspective, `curl` in the shell represents an exceptional tool for operational glue, health probes, provisioning boots, and one-off administrative scripts.
However, relying on `curl` and shell scripting for critical path, high-throughput, or transactional business workflows constitutes technical debt that violates architectural resilience standards.

When evaluating whether to maintain a shell-based HTTP client or transition to a compiled language (Go, Rust) or managed runtime (Python, Node.js), evaluate three architectural criteria:

```
+---------------------------+-----------------------------------+-----------------------------------+
| Capability                | curl + POSIX Shell                | Dedicated Runtime (Go / Rust)     |
+---------------------------+-----------------------------------+-----------------------------------+
| Retry Jitter              | None (deterministic doubling)     | Full / Decorrelated Jitter        |
| Concurrency & Pooling     | Process forks (O(N) fork overhead)| Epoll / kqueue Connection Pools   |
| Circuit Breaking          | None (blind retries hammer outage)| Adaptive Circuit Breakers (Hystrix|
| Context Propagation       | Manual header injection           | W3C TraceContext OpenTelemetry    |
| Memory Footprint          | Subshell buffers in memory        | Zero-copy streaming pipelines     |
+---------------------------+-----------------------------------+-----------------------------------+
```

### Thundering Herds and Lack of Jitter

`curl`'s built-in retry backoff is deterministic.
If 10,000 edge nodes run a bash script querying an identity provider every minute, a 5-second network hiccup will cause all 10,000 nodes to retry at second 1, second 2, and second 4 in unison.
This creates a destructive client-induced denial-of-service attack.
A real service client must employ randomized full jitter:

```text
T_sleep = random(0, min(T_max, T_base * 2^attempt))
```

### Transactional Idempotency and Tracing

Shell pipelines lack native mechanisms to coordinate distributed transaction states.
In Go or Rust, HTTP clients wrapped with OpenTelemetry instrumentation inject W3C `traceparent` headers, `context` deadlines propagate across RPC hops, and the service code can allocate cryptographically random `Idempotency-Key` values tied to transactional outboxes.
In shell, managing stateful idempotency and distributed tracing requires fragile external scaffolding.

As a staff rule, use `curl` for deployment orchestration, container liveness checks, and system setup scripts where dependencies must remain minimal.
The moment an HTTP interaction involves non-idempotent business transactions, requires concurrent request pooling, or operates in an environment where client retry storms could degrade upstream infrastructure, transition the pipeline to a compiled program.

## Interview questions

> [!question] L5: What is the difference between `--connect-timeout` and `--max-time` in curl, and which error code is returned when either expires?
>
> > [!success]- Answer
> > `--connect-timeout` sets the maximum time allowed to establish the network connection, encompassing DNS resolution, TCP handshake, and TLS/QUIC negotiation.
> > `--max-time` (`-m`) bounds the entire lifespan of the transfer, from initial invocation through full response body consumption.
> > Both timeouts return exit code 28 (`CURLE_OPERATION_TIMEDOUT`) when triggered.
> >
> > Follow-up: Why is configuring `--max-time` potentially hazardous on large artifact downloads, and what flag pair should be used instead?

> [!question] L5: Why does a shell script checking `$?` after `curl --retry 3 https://example.com/api` see exit code 0 even when the server returns an HTTP 500 error?
>
> > [!success]- Answer
> > `curl` considers any completed HTTP request-response exchange a success at the transport protocol layer, regardless of the application HTTP status code.
> > Without `--fail` (`-f`) or `--fail-with-body`, `curl` exits with status 0 upon receiving a 500 response.
> > Adding `--fail` or `--fail-with-body` instructs `curl` to return exit code 22 (`CURLE_HTTP_RETURNED_ERROR`) on response codes 400 or greater.
> >
> > Follow-up: What is the practical operational drawback of using `--fail` compared to `--fail-with-body`?

> [!question] L6: Predict the exact output of this command when connecting to a mock server that returns HTTP 503 twice before returning HTTP 200, and explain the underlying kernel/stream mechanism: `response=$(curl -s --retry 3 "http://127.0.0.1:$PORT")`
>
> > [!success]- Answer
> > The output captured in `$response` will be the concatenation of the first 503 response body, the second 503 response body, and the final 200 response body.
> > When `curl` writes to standard output, its destination is a non-seekable pipe or pseudo-terminal.
> > `curl` only invokes `ftruncate(2)` to discard partial data from failed attempts when writing to a regular file opened via `-o`.
> > Because `curl` never truncates standard output (it has no output filename there, and a pipe could not be rewound anyway: `lseek(2)` fails with `ESPIPE`), body data emitted during earlier attempts remains in the buffer.
> > Each 503 counts as a retryable `CURLE_OK` transfer without `-f`, so with no usable `Retry-After:` (the lab's mock server sends `Retry-After: 0`) the default backoff of 1 s then 2 s applies before the 200 arrives.
> >
> > Follow-up: How do you rewrite this command to prevent corrupting the captured output?

> [!question] L6: Debug this script: why does it exit immediately with code 7 without retrying when querying a local microservice during deployment boot?
> ```sh
> #!/bin/sh
> curl -s -S --retry 5 --retry-delay 2 http://127.0.0.1:8080/health
> ```
>
> > [!success]- Answer
> > If the microservice has not yet bound port 8080, the kernel rejects the connection with `ECONNREFUSED` (`CURLE_COULDNT_CONNECT`, exit code 7).
> > By default, `curl`'s `--retry` flag only retries timeouts, DNS failures, FTP 4xx replies, and specific transient HTTP status codes (408, 429, 500, 502, 503, 504, 522, 524).
> > Connection refused is treated as a fatal non-transient error unless `--retry-connrefused` is explicitly specified.
> > Adding `--retry-connrefused` instructs `curl` to retry when `ECONNREFUSED` is encountered.
> >
> > Follow-up: Does `--retry-connrefused` retry route errors such as `EHOSTUNREACH`?

> [!question] L6: Why is retrying an HTTP POST request fundamentally more hazardous than retrying an HTTP PUT request, and how does standard input complicate POST retries in shell scripts?
>
> > [!success]- Answer
> > According to RFC 9110 Section 9.2.2, `PUT` is idempotent while `POST` is non-idempotent.
> > If a timeout occurs after the server commits a `POST` request, retrying the request duplicates the server mutation.
> > Furthermore, if the request body is streamed from standard input (`-T -`), `curl` consumes the un-seekable pipe during the first attempt, and every retry reads the exhausted pipe again and uploads an empty body (measured with curl 8.22.0).
> > `-d @-` is the trap that is not one: `curl` reads it into memory before the first attempt, so a retry resends the full body, which makes the duplicate-mutation hazard of a retried `POST` more likely, not less.
> > Safe retries of `POST` requests require a replayable body (memory or a seekable file) and server-side deduplication via an `Idempotency-Key` header.
> >
> > Follow-up: How does an API gateway utilize an `Idempotency-Key` header to protect backend handlers?

> [!question] L7: When designing an operational shell tool that runs on 50,000 production servers to fetch dynamic routing tables, why is relying on `curl --retry` hazardous at scale, and how must the retry backoff be engineered?
>
> > [!success]- Answer
> > `curl`'s built-in retry mechanism employs deterministic exponential backoff without random jitter.
> > If an upstream routing service experiences a transient glitch, 50,000 servers will synchronize their retries at exact intervals ($1s, 2s, 4s, 8s$), creating massive thundering herd spikes that overwhelm the recovering backend.
> > At fleet scale, retries must be wrapped in a custom loop that applies randomized full jitter or decorrelated jitter calculated via arithmetic or `awk`.
> > The fleet should also query a local caching proxy or circuit breaker to prevent cascading backend saturation.
> >
> > Follow-up: Write a mathematical formula for full jitter and implement it using standard POSIX shell tools.

> [!question] L7: How does Happy Eyeballs v2 (RFC 8305) interact with `--connect-timeout` in dual-stack environments, and what happens if DNS returns multiple A and AAAA records?
>
> > [!success]- Answer
> > `curl` initiates an IPv6 connection attempt first, with a head start set by `--happy-eyeballs-timeout-ms` (default 200 ms, `man curl`; RFC 8305 recommends 250 ms).
> > If the IPv6 attempt does not connect within that period, an IPv4 connection attempt begins in parallel.
> > The overall `--connect-timeout` serves as a global budget covering all parallel and sequential connection attempts across the entire address set.
> > The first connection to be established is used (`man curl`), while remaining in-flight sockets are closed.
> >
> > Follow-up: What system call does the kernel use to notify `curl` that a non-blocking TCP socket has connected successfully or failed?

> [!question] L7: Explain how `curl` handles the `Retry-After:` response header internally, how it interacts with `--retry-max-time`, and what edge case could cause `curl` to skip retries entirely.
>
> > [!success]- Answer
> > Added in curl 7.66.0, `tool_operate.c` queries `CURLINFO_RETRY_AFTER` to parse delay-seconds or HTTP-date timestamps.
> > If present on any response `curl` treats as retryable (408, 429, 500, 502, 503, 504, 522, 524), `curl` overrides its exponential backoff and sleeps for the server-specified duration (`retry_sleep()` in `src/tool_operate.c`).
> > However, if adding the `Retry-After:` duration to the elapsed time would exceed `--retry-max-time`, `curl` aborts immediately with a warning ("The Retry-After: time would make this command line exceed the maximum allowed time for retries.") and does not perform the retry.
> > Additionally, if the server emits `Retry-After: 0`, or a date in the past (returned as zero since curl 8.12.0), `retry_sleep()`'s `if(retry_after)` check treats zero as false and falls back to `--retry-delay` or the default exponential backoff.
> >
> > Follow-up: What vulnerability can occur if an untrusted server returns a maliciously large `Retry-After:` header to an automated script?

## Related

Prerequisites: [[curl-in-Depth]]

Next: [[When-to-Stop-Using-Text-Tools]]

See also: [[jq-Language]], [[jq-Paths-and-Updates]], [[jq-Streaming-Large-Inputs]], [[yq-Variants-and-YAML-Hazards]], [[When-to-Stop-Using-Text-Tools]]

API Engineering goes deeper in [[20-API-Engineering/README|API Engineering]]: [[20-API-Engineering/16-Resilience-Rate-Limiting-and-Idempotency/README|Resilience Rate Limiting and Idempotency]], [[20-API-Engineering/02-TLS-Connections-and-Intermediaries/README|TLS Connections and Intermediaries]]; start with [[Timeout-Taxonomy-Connect-Read-Write-Pool-and-Deadline-Propagation]], [[Retries-Exponential-Backoff-Full-vs-Decorrelated-Jitter-and-Stamina]].

## Further reading

- [RFC 9110: HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110.html): The authoritative IETF specification defining HTTP method idempotency, status code semantics, and `Retry-After:` handling.
- [RFC 8305: Happy Eyeballs Version 2](https://www.rfc-editor.org/rfc/rfc8305.html): Details the dual-stack connection racing algorithm that refines RFC 6555, whose pacing the `curl` manual cites for its IPv6 head start.
- [curl Source: src/tool_operate.c](https://github.com/curl/curl/blob/master/src/tool_operate.c): The primary implementation file containing `retrycheck()`, `retry_sleep()`, and output file truncation logic.
- [POSIX.1-2024 Standard](https://pubs.opengroup.org/onlinepubs/9799919799/): Standard definitions for `connect`, `poll`, `ftruncate`, `lseek`, and shell exit code handling.
- [AWS Architecture: Exponential Backoff And Jitter](https://aws.amazon.com/blogs/architecture/exponential-backoff-and-jitter/): Marc Brooker's 2015 simulation-based analysis demonstrating why unjittered exponential backoff keeps clients clustered and how full and decorrelated jitter spread them out.
- [Stripe API: Idempotent Requests](https://stripe.com/docs/api/idempotent_requests): Production architectural reference on preventing duplicate state mutations during client network timeouts.
