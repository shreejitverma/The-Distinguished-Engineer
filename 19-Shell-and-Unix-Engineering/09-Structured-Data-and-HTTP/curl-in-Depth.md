---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://curl.se/docs/manpage.html"
  - "https://curl.se/libcurl/c/"
  - "https://github.com/curl/curl"
  - "https://everything.curl.dev/"
  - "https://www.rfc-editor.org/rfc/rfc9110"
  - "https://www.rfc-editor.org/rfc/rfc9112"
  - "https://www.rfc-editor.org/rfc/rfc9113"
  - "https://www.rfc-editor.org/rfc/rfc9000"
  - "https://www.rfc-editor.org/rfc/rfc9114"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/getaddrinfo.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/socket.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/connect.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/poll.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2023-38545"
  - "https://nvd.nist.gov/vuln/detail/CVE-2018-1000007"
  - "https://nvd.nist.gov/vuln/detail/CVE-2014-0138"
  - "https://daniel.haxx.se/blog/2015/09/11/unnecessary-use-of-curl-x/"
  - "https://curl.se/docs/CVE-2023-38545.html"
  - "https://www.rfc-editor.org/rfc/rfc9110#section-15.4.4"
  - "https://www.rfc-editor.org/rfc/rfc9112#section-6.3"
  - "https://www.rfc-editor.org/rfc/rfc1928"
  - "https://github.com/curl/curl/blob/master/lib/multihandle.h"
  - "https://github.com/curl/curl/blob/master/lib/http.c"
  - "https://github.com/curl/curl/blob/master/lib/http.h"
  - "https://github.com/curl/curl/blob/master/lib/url.c"
  - "https://github.com/curl/curl/blob/master/lib/conncache.c"
  - "https://github.com/curl/curl/blob/master/lib/connect.h"
  - "https://github.com/curl/curl/blob/master/lib/urldata.h"
  - "https://github.com/curl/curl/blob/master/lib/progress.c"
  - "https://github.com/curl/curl/blob/master/lib/easy.c"
  - "https://github.com/curl/curl/blob/master/lib/vdns/dnscache.c"
  - "https://github.com/curl/curl/blob/master/include/curl/curl.h"
  - "https://github.com/curl/curl/blob/master/src/tool_main.c"
  - "https://github.com/curl/curl/blob/master/src/tool_operate.c"
  - "https://github.com/curl/curl/blob/master/src/tool_getparam.c"
  - "https://github.com/curl/curl/blob/master/src/tool_cb_wrt.c"
  - "https://github.com/curl/curl/blob/master/src/tool_cfgable.c"
  - "https://packages.debian.org/bookworm/curl"
  - "https://pkgs.alpinelinux.org/packages?name=curl&branch=v3.20"
  - "https://packages.ubuntu.com/noble/curl"
  - "https://www.freshports.org/ftp/curl/"
  - "https://github.com/curl/curl/blob/master/docs/cmdline-opts/data-raw.md"
  - "https://github.com/curl/curl/blob/master/docs/cmdline-opts/unix-socket.md"
  - "https://github.com/curl/curl/blob/master/docs/cmdline-opts/abstract-unix-socket.md"
  - "https://github.com/curl/curl/blob/master/lib/cf-socket.c"
  - "https://github.com/curl/curl/blob/master/lib/curlx/nonblock.c"
  - "https://github.com/curl/curl/blob/master/lib/select.c"
  - "https://github.com/apple-oss-distributions/curl"
  - "https://github.com/freebsd/freebsd-src/blob/releng/14.1/bin/sh/sh.1"
---

# curl in Depth

> [!summary] Claim
> The `curl` command-line utility is a thin, state-machine-driven CLI wrapper over `libcurl` whose correct use in production pipelines requires understanding its separation between protocol execution and CLI option parsing, HTTP status codes versus shell exit codes, and transport-level connection pooling.

Part of [Structured Data and HTTP](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `curl` translates CLI arguments into a `struct OperationConfig`, instantiates an internal `libcurl` multi handle, and runs an asynchronous socket state machine (`lib/multi.c`) driving POSIX non-blocking networking system calls.
- Rule: Always invoke `curl` in automated scripts with `-sS` (silent progress meter, loud errors) and `--fail-with-body` (exit code 22 on HTTP 4xx/5xx while writing response payload to output sinks).
- Trap: Using `-X POST` with `-L` forces the custom request string `POST` across subsequent redirects, ignoring the GET rewrite RFC 9110 allows on 301, 302, and 303 responses, so the follow-up request is a `POST` with no body and no `Content-Length` (measured with curl 8.22.0); curl 8.16.0 added `--follow` to fix this.
- Portability: Modern features such as `--fail-with-body` (added in 7.76.0), `--json` (added in 7.82.0), and `%{json}` telemetry write-out (added in 7.70.0) require version guards when targeting base enterprise containers or older macOS defaults.
- When not to use: Do not use `curl` CLI inside hot loops for high-throughput microservice communication where the process spawning overhead (`fork(2)` and `execve(2)`) and repeated TLS handshakes dominate; use a long-lived application connection pool instead.

## Mental model

```mermaid
flowchart TD
  CLI["CLI Invocations<br/>(argv, .curlrc, stdin)"] --> PARSE["tool_getparam.c<br/>(getparameter / OperationConfig)"]
  PARSE --> MULTI["lib/easy.c & lib/multi.c<br/>(curl_multi_perform / multi_runsingle state engine)"]
  MULTI --> DNS["DNS Engine<br/>(Threaded getaddrinfo / c-ares / --resolve)"]
  DNS --> POOL["Connection Cache<br/>(lib/conncache.c pool / lib/url.c matching)"]
  POOL --> PROTO["Protocol Layer<br/>(TLS Handshake / ALPN / HTTP/1.1 / HTTP/2 / HTTP/3)"]
  PROTO --> WIRE["POSIX Socket Calls<br/>(socket, connect, poll, send, recv)"]
  WIRE --> SINK["Output & Telemetry Engine<br/>(tool_cb_wrt.c / --write-out / --fail-with-body)"]
  SINK --> STDOUT["stdout / File Sink<br/>(Captured Payload)"]
  SINK --> RC["Process Exit Status<br/>(0=Success, 22=HTTP Error, 23=EPIPE, 28=Timeout)"]
```

The diagram traces the lifecycle of a `curl` invocation from command-line argument ingestion to process termination.
The CLI front-end (`src/tool_*.c`) parses arguments into operational configuration structures, checks for `.curlrc` configuration files, and initializes an easy handle attached to a multi handle.
The transfer engine advances through discrete non-blocking states (`INIT`, `CONNECT`, `PROTOCONNECT`, `DO`, `PERFORMING`, `DONE`), resolving hostnames via asynchronous worker threads or custom resolver tables before querying the connection cache.
Once an active or cached connection is selected, protocol engines negotiate TLS parameters, ALPN wire protocols, and HTTP framing over underlying POSIX socket descriptors monitored by `poll(2)` or `select(2)`.
Incoming data streams pass through write callbacks (`tool_write_cb`) that route payloads to standard output or filesystem targets, compute telemetry metrics (`--write-out`), evaluate HTTP status codes against failure flags (`--fail` and `--fail-with-body`), and emit the final integer exit status to the calling shell.

## How it works

### 1. Architecture: The CLI Front-End vs libcurl

The `curl` binary is architecturally decoupled into two distinct software layers:
The tool layer (`src/tool_*.c`) implements the command-line interface, argument parsing, terminal detection, progress metering, and file input/output management.
The library layer (`lib/`) implements `libcurl`, a cross-platform, asynchronous network transfer engine supporting over thirty protocols.

When executed, `curl` enters `main()` in `src/tool_main.c` and calls `operate()` in `src/tool_operate.c`.
The tool parses options sequentially using `getparameter()` in `src/tool_getparam.c`, populating a linked list of `struct OperationConfig` structures.
Each `OperationConfig` contains transfer targets, HTTP method configurations, header linked lists, TLS parameters, and output destinations.
Crucially, `operate()` inspects `argv[1]` for the `-q` or `--disable` flag.
If `-q` is not passed as the literal first argument, `parseconfig()` loads and executes directives from the user's `.curlrc` file before command-line flags are evaluated.
Passing `-q` anywhere other than the first position (`argv[1]`) silently evaluates `.curlrc` (the `C_DISABLE` case in `getparameter()` is a deliberate no-op, and the man page says `-q` works only "as the first parameter on the command line"), introducing non-deterministic behavior in script environments where user configuration files alter proxy or timeout defaults.

Once arguments are validated, `operate()` dispatches to `serial_transfers()` or `parallel_transfers()` (when `-Z` or `--parallel` is enabled).
Under the hood, even single transfers managed by `curl_easy_perform()` in `lib/easy.c` do not execute separate synchronous loops.
Instead, `easy_perform()` in `lib/easy.c` allocates an internal multi handle via `Curl_multi_handle()` and drives the transfer through `curl_multi_perform()` in `lib/multi.c`.
This unified architecture means all transfers in `curl` share the identical asynchronous state machine.

### 2. The Internal State Machine and POSIX Networking

The core transfer engine in `lib/multi.c` operates as an event-driven finite state machine.
Each transfer handle transitions through a sequence of internal states tracked by `data->mstate` (the `CURLMstate` enum in [`lib/multihandle.h`](https://github.com/curl/curl/blob/master/lib/multihandle.h), driven by `multi_runsingle()` in `lib/multi.c`):

1. `MSTATE_INIT`: The start state; it is followed by `MSTATE_PENDING` (no connection available yet, waiting for one) and `MSTATE_SETUP` (start a new transfer).
2. `MSTATE_CONNECT`: Name resolution and transport connection establishment have been sent off.
3. `MSTATE_CONNECTING`: Non-blocking socket connect in progress.
4. `MSTATE_PROTOCONNECT`: Protocol handshake initiation, including TLS negotiation and ALPN wire protocol exchange.
5. `MSTATE_PROTOCONNECTING`: Completion of cryptographic handshakes and TLS session validation.
6. `MSTATE_DO`: Start sending the protocol request (part 1), such as the HTTP request headers.
7. `MSTATE_DOING` and `MSTATE_DOING_MORE`: Continue sending the request (part 1), then send its second part where a protocol needs one.
8. `MSTATE_DID`: Request transmission complete.
9. `MSTATE_PERFORMING`: Transferring data: reading response headers and response body chunks from the wire, and sending any upload body.
10. `MSTATE_RATELIMITING`: Voluntary sleep intervals when `--limit-rate` is exceeded.
11. `MSTATE_DONE`: Post-transfer protocol operations and return of the connection to the pool.
12. `MSTATE_COMPLETED`: Operation complete, followed by `MSTATE_MSGSENT` once the completion message is queued for `curl_multi_info_read()`; the `--write-out` formatting runs afterwards in the tool (`src/tool_writeout.c`), not inside this state machine.

During the `MSTATE_CONNECT` phase, `curl` resolves the target hostname.
By default on modern Unix platforms, `libcurl` utilizes an asynchronous threaded resolver (`lib/vdns/asyn-thrdd.c` in the current tree, formerly `lib/asyn-thread.c`).
A dedicated POSIX thread executes `getaddrinfo(3)`, avoiding blocking the main process loop during slow DNS resolutions.
When `--resolve <host:port:address>` is specified on the command line, `curl` bypasses `getaddrinfo(3)` entirely.
The `--resolve` directive (`CURLOPT_RESOLVE`) injects a custom `struct Curl_dns_entry` directly into the internal DNS cache via `Curl_loadhostpairs()`, which now lives in [`lib/vdns/dnscache.c`](https://github.com/curl/curl/blob/master/lib/vdns/dnscache.c) (earlier releases kept it in `lib/hostip.c`).
This allows operators to test specific load balancers, origin nodes, or staging IPs without mutating `/etc/hosts` or invalidating TLS Server Name Indication (SNI) and `Host` headers.

Once an address is resolved, `curl` opens the socket in `socket_open()` in [`lib/cf-socket.c`](https://github.com/curl/curl/blob/master/lib/cf-socket.c), passing the family, type, and protocol from the resolved address (for example `AF_INET` or `AF_INET6` with `SOCK_STREAM`).
On platforms that define `SOCK_CLOEXEC` it is added to the socket type; otherwise `curl` sets `FD_CLOEXEC` with `fcntl(2)`.
The descriptor must be non-blocking for a non-blocking connect: where `SOCK_NONBLOCK` is defined (for example Linux; NetBSD only from 6.1) it is added to the type at `socket(2)` time, and elsewhere `curlx_nonblock()` in `lib/curlx/nonblock.c` sets `O_NONBLOCK` with `fcntl(2)` (`F_GETFL` then `F_SETFL`), falling back to `ioctl(2)` `FIONBIO` where `fcntl` is unavailable.
It initiates the TCP three-way handshake via `connect(2)`.
Because the socket is non-blocking, `connect(2)` returns `-1` with `errno` set to `EINPROGRESS`, which `lib/cf-socket.c` treats as "in progress" rather than as an error.
The multi engine waits for socket readiness with `poll(2)` when it is available and falls back to `select(2)` otherwise (`lib/select.c`), awaiting `POLLOUT` to signal completion of the TCP handshake.

### 3. Connection Pooling and Socket Reuse

Connection setup represents a primary latency bottleneck in networked systems.
A standard HTTPS connection requires DNS resolution (1 round trip), TCP three-way handshake (1 round trip), and TLS 1.3 handshake (1 round trip), totaling 3 round trips before the first HTTP request byte can be transmitted.

To mitigate this, `libcurl` incorporates an internal connection cache (`lib/conncache.c`).
When `curl` processes multiple URLs in a single invocation (e.g. `curl https://api.example.com/v1 https://api.example.com/v2`), or when running sequential requests through a persistent handle, it checks the connection pool before opening a new socket.
The pool itself lives in `lib/conncache.c`, but the reuse decision is made by `url_match_conn()` and its `url_match_*()` helpers in [`lib/url.c`](https://github.com/curl/curl/blob/master/lib/url.c), called from `url_find_or_create_conn()`; a pooled connection is reusable only when all of the following match:
1. Target protocol scheme (`http` versus `https`).
2. Destination hostname and port.
3. Proxy configuration and proxy authentication credentials.
4. TLS configuration parameters (CA bundle, cipher suites, client certificates, SNI).
5. Local network interface binding (`--interface`).
6. Authentication credentials (unless NTLM/Kerberos connection binding semantics forbid sharing).

When an idle connection matches these constraints and the server has not closed the socket (checked by `Curl_conn_is_alive()`, called from `lib/conncache.c` before reuse), `curl` skips DNS, TCP, and TLS negotiation, immediately entering `MSTATE_DO`.
Under HTTP/2 (`--http2`) and HTTP/3 (`--http3`), the connection pool enables multiplexing: multiple concurrent transfers share a single underlying TCP/TLS or QUIC connection, allocating independent stream identifiers without head-of-line blocking at the transport layer.

### 4. HTTP Request Crafting: Methods, Headers, and Bodies

Shell engineers frequently misunderstand how `curl` constructs HTTP wire requests.
The command-line flags interact according to strict internal rules:

#### Methods and the `-X` Hazard
The `-X` / `--request` flag sets `config->customrequest` in `src/tool_getparam.c`, mapping directly to `CURLOPT_CUSTOMREQUEST`.
Crucially, `CURLOPT_CUSTOMREQUEST` does NOT alter `libcurl`'s internal HTTP state machine; it only overrides the verb string printed into the request line of the HTTP frame (`lib/http.c`).
If a script invokes `curl -X POST https://example.com/api`, `curl` writes `POST /api HTTP/1.1` but does not configure the transfer as a standard POST operation.
Conversely, passing `-d "payload"` or `--data "payload"` sets `CURLOPT_POST` and configures `CURLOPT_POSTFIELDS`.
This instructs `curl` to automatically send the `POST` method, compute the `Content-Length` header, and set the default `Content-Type: application/x-www-form-urlencoded`.

The most dangerous pitfall occurs when combining `-X POST` with `-L` (`--location` to follow redirects).
[RFC 9110 Section 15.4.4](https://www.rfc-editor.org/rfc/rfc9110#section-15.4.4) says that after a `303 See Other` the user agent can perform a retrieval request (a `GET` or `HEAD`) on the new URI.
For historical reasons, Sections 15.4.2 and 15.4.3 also allow a user agent to change `301 Moved Permanently` and `302 Found` from POST to GET.
When `curl` receives such a response to a `-d` POST, `libcurl` switches its internal method to `HTTPREQ_GET` (lab test 10, measured with curl 8.22.0: `-d x=1 -L` sends `GET` after 301, 302, and 303).
However, because `CURLOPT_CUSTOMREQUEST` was set to `POST`, `Curl_http_method()` in [`lib/http.c`](https://github.com/curl/curl/blob/master/lib/http.c) overrides the outgoing request verb with the `STRING_CUSTOMREQUEST` string unless `data->state.http_ignorecustom` is set.
The client consequently transmits a `POST` request to the redirect URL, but because the internal state machine switched to GET, it transmits NO body and NO `Content-Length` header (lab test 10, measured with curl 8.22.0 against the mock server after 301, 302, and 303: the server sees `method=POST content_length=absent`).
The destination server receives an unexpected bodiless POST, which under [RFC 9112 Section 6.3](https://www.rfc-editor.org/rfc/rfc9112#section-6.3) has a zero-length body, so it typically rejects it rather than waiting for bytes.
The man page entry for `-X` warns about exactly this and recommends `--follow` (added in 8.16.0), which keeps the `-X` method only for 307 and 308 and may reset it to GET for 301, 302, and 303.
The rule is absolute: NEVER use `-X POST -d "..."`; use `-d "..."` alone, and reserve `-X` for methods with no dedicated option, such as `PATCH` or `DELETE`, paired with `--follow` rather than `-L` when redirects matter.

#### Header Manipulation
Headers configured with `-H` / `--header` populate a linked list (`struct curl_slist`).
The tool provides three distinct header behaviors based on syntax:
1. Standard Header: `-H "Authorization: Bearer token"` transmits the header and value separated by a colon.
2. Default Header Suppression: `-H "Accept:"` (header name followed by a colon with no trailing value) instructs `curl` to completely suppress its internal default header.
By default, `curl` emits `Accept: */*`; passing `-H "Accept:"` omits the `Accept` line from the wire frame entirely.
3. Empty Header Transmission: `-H "X-Empty-Tag;"` (header name followed by a semicolon) instructs `curl` to transmit an empty header with no value over the wire: `X-Empty-Tag:`.
Lab test 8 proves both behaviors against the mock server: `Accept:` is absent from the received headers and `X-Custom:` is present.

#### Payload Transmission: Newline Stripping and `--data-raw`
The `-d` / `--data` option contains an ancient legacy behavior: when reading from a file via `-d @filename`, `curl` automatically strips all carriage returns, newline characters, and null bytes from the input stream before transmitting it ([man page](https://curl.se/docs/manpage.html#-d); lab test 5 measures 15 bytes sent for an 18-byte, 3-line file).
If a script sends multi-line JSON, YAML, cryptographic private keys, or PEM certificates via `-d @cert.pem`, `curl` silently removes the line breaks, corrupting the data structure.
To preserve exact byte content, scripts must use `--data-binary @filename`.

Furthermore, `-d` interprets a leading `@` character as a file path indicator.
If an application constructs a command using `-d "$USER_INPUT"`, and `$USER_INPUT` begins with `@/etc/passwd`, `curl` will open `/etc/passwd` and transmit its contents to the remote server!
To prevent arbitrary local file disclosure vulnerabilities, `curl` 7.43.0 introduced `--data-raw` (the option source file `docs/cmdline-opts/data-raw.md` records `Added: 7.43.0`).
`--data-raw` disables the special interpretation of `@`, treating all leading `@` characters as literal payload data.

In `curl` 7.82.0, `--json` was introduced ([man page](https://curl.se/docs/manpage.html#--json)).
`--json` combines multiple operations safely:
1. It sends data as raw binary (equivalent to `--data-binary`), preserving all internal formatting and newlines.
2. It automatically appends `Content-Type: application/json` and `Accept: application/json` to the request headers if they are not already explicitly configured with `-H`.
3. It concatenates repeated `--json` pieces with no separator instead of joining them with `&` (standard `-d` joins multiple instances with ampersands for form-encoding).

### 5. Output Processing and Exit Status Mechanics

Unix pipeline integration requires strict control over standard output, standard error, and exit codes.

#### Exit Codes vs HTTP Status Codes
By default, `curl` considers an HTTP transaction successful if the transport and application layers exchanged valid frames.
If an API server responds with `HTTP/1.1 404 Not Found` or `HTTP/1.1 500 Internal Server Error`, `curl` writes the server's error payload to stdout and exits with status `0`!
In a shell pipeline such as `curl https://api.example.com/item | jq .data`, a 404 response passing HTML or JSON error messages will not cause `curl` to report failure to the shell.

To force `curl` to fail on HTTP errors, engineers historically used `-f` / `--fail`.
Under `-f`, any HTTP response code `>= 400` causes `curl` to exit with status `22` (`CURLE_HTTP_RETURNED_ERROR`; [man page](https://curl.se/docs/manpage.html#-f), and lab test 2 shows exit 22 with an empty body on a 404).
However, `-f` contains a severe flaw: it completely suppresses the server's response body.
When an API returns `400 Bad Request` with a helpful JSON diagnostic payload `{"error": "invalid_parameter", "field": "email"}`, `-f` discards the JSON body entirely, leaving the engineer with no diagnostic information.
To resolve this, `curl` 7.76.0 introduced `--fail-with-body`.
Under `--fail-with-body`, `curl` writes the error body to stdout or output files for inspection while still terminating with exit status `22` to alert the calling shell (lab test 3; the two options are mutually exclusive per the man page).

#### Telemetry Extraction via `--write-out`
Rather than parsing raw HTTP header text using `grep` or `awk`, engineers should use the `--write-out` (`-w`) formatting engine (`src/tool_writeout.c`).
`--write-out` accepts format strings containing `%{variable}` tokens that access internal `libcurl` transfer metrics via `curl_easy_getinfo()`:

- `%{http_code}` / `%{response_code}`: The HTTP response status code (e.g. `200`, `404`).
- `%{time_total}`: Total duration of the transfer in seconds with microsecond resolution.
- `%{time_namelookup}`: Time from invocation until DNS resolution completed.
- `%{time_connect}`: Time from invocation until remote TCP connection completed.
- `%{time_appconnect}`: Time from invocation until SSL/TLS handshake completed.
- `%{time_pretransfer}`: Time until protocol negotiation completed and request dispatch began.
- `%{time_starttransfer}`: Time until server returned the first byte of response (Time To First Byte / TTFB).
- `%{size_download}`: Total number of bytes downloaded in the response body.
- `%{speed_download}`: Average download speed in bytes per second.
- `%{ssl_verify_result}`: Result of peer SSL certificate verification (0 indicates success).
- `%{json}`: Emits a comprehensive, structured JSON document containing all transfer metrics and telemetry in a single machine-readable object (added in 7.70.0 per the [man page](https://curl.se/docs/manpage.html#-w)).

#### Broken Pipes in Pipelines: Exit Code 23
When piping `curl` into utilities that terminate early (such as `curl https://example.com/large.csv | head -n 1`), a write error occurs.
`head` reads one line and exits, causing the operating system kernel to close the reading end of the Unix pipe.
The tool sets `SIGPIPE` to `SIG_IGN` in `main()` ([`src/tool_main.c`](https://github.com/curl/curl/blob/master/src/tool_main.c)), so instead of being killed by the signal (status 141), `curl` sees the write fail: `fwrite(3)` fails with `errno = EPIPE`.
`tool_write_cb` in [`src/tool_cb_wrt.c`](https://github.com/curl/curl/blob/master/src/tool_cb_wrt.c) detects that `fwrite` returned fewer bytes than requested and returns `CURL_WRITEFUNC_ERROR`.
`libcurl` immediately aborts the transfer with `CURLE_WRITE_ERROR`, and the tool exits with status `23` (measured with curl 8.22.0: `curl -sS file:///dev/zero | head -c 1` gives pipe statuses `23 0` and prints `curl: (23) Failure writing output to destination, passed 16384 returned 0`).
If the shell script runs under `set -e` and `set -o pipefail`, exit status `23` aborts the calling script unless explicitly handled.

## Numbers and limits

| Property / Metric | Bound / Limit | Specification / Source | Consequence in Production |
| :--- | :--- | :--- | :--- |
| Default Write Buffer | 16,384 bytes (16 KiB) | `CURL_MAX_WRITE_SIZE` in `include/curl/curl.h` | Maximum chunk size passed to `tool_write_cb` per call (the exit 23 message reads `passed 16384 returned 0`). |
| Maximum Read Buffer | 10,485,760 bytes (10 MiB) | `CURL_MAX_READ_SIZE` in `include/curl/curl.h` | Upper ceiling when tuning the receive buffer via `CURLOPT_BUFFERSIZE`. |
| Maximum HTTP Header Line | 102,400 bytes (100 KiB) | `CURL_MAX_HTTP_HEADER` in `include/curl/curl.h` | Caps the buffer one header line is assembled in (`data->state.headerb` in `lib/url.c`), so a never-ending header line cannot grow memory without bound; all response headers together are capped at 300 KiB (`MAX_HTTP_RESP_HEADER_SIZE` in `lib/http.h`), beyond which the transfer fails with `CURLE_RECV_ERROR` ("Too large response headers"). |
| Maximum Input Length | 8,000,000 bytes (8 MB) | `CURL_MAX_INPUT_LENGTH` in `lib/urldata.h` | A precaution against abuse and junk input on string inputs to `libcurl`, URLs included. |
| SOCKS5 Hostname Limit | 255 bytes | RFC 1928 Section 5 / CVE-2023-38545 | In libcurl 7.69.0 through 8.3.0 a longer hostname could be copied into the heap download buffer (16 kB by default) during a slow SOCKS5 handshake. |
| Default Connect Timeout | 300 seconds (5 min) | `DEFAULT_CONNECT_TIMEOUT` (300000 ms) in `lib/connect.h` | A connect to a black-holed address can stall for 5 minutes without explicit `--connect-timeout`. |
| Maximum Redirect Hops | 50 redirects | `DEFAULT_MAXREDIRS`, assigned in `src/tool_cfgable.c`; man page `--max-redirs` | Prevents infinite redirect loops when `-L` is enabled; tunable via `--max-redirs`; bare `libcurl` defaults to 30 (`lib/url.c`). |
| Minimum Progress Interval | 1 second | `progress_calc()` and the 1,000,000 microsecond check in `lib/progress.c` | The progress meter redraws at most once per second (there is no `CURL_TIMEOUT_PROGRESS` constant). |
| Exit Code: Success | 0 | `CURLE_OK` in `curl/curl.h` | Normal successful completion of network transfer. |
| Exit Code: Malformed URL | 3 | `CURLE_URL_MALFORMAT` in `curl/curl.h` | URL-glob brackets such as `[id]` without `-g`, or illegal characters, trigger immediate parse termination (verified in lab test 6). |
| Exit Code: Host Unresolved | 6 | `CURLE_COULDNT_RESOLVE_HOST` in `curl/curl.h` | DNS resolution failure or domain does not exist. |
| Exit Code: Connect Failure | 7 | `CURLE_COULDNT_CONNECT` in `curl/curl.h` | Connection refused, host unreachable, or firewall drop. |
| Exit Code: HTTP Error Flag | 22 | `CURLE_HTTP_RETURNED_ERROR` in `curl/curl.h` | Returned when HTTP status code `>= 400` under `-f` or `--fail-with-body` (verified in lab). |
| Exit Code: Write / Broken Pipe | 23 | `CURLE_WRITE_ERROR` in `curl/curl.h` | Downstream pipeline consumer closed standard input while transfer was active (measured: pipe statuses `23 0` for `curl` piped into `head -c 1`). |
| Exit Code: Operation Timeout | 28 | `CURLE_OPERATION_TIMEDOUT` in `curl/curl.h` | Reached timeout configured via `-m` / `--max-time` or `--connect-timeout`. |
| Exit Code: TLS Handshake Fail | 35 | `CURLE_SSL_CONNECT_ERROR` in `curl/curl.h` | TLS protocol version mismatch, cipher negotiation failure, or alert. |
| Exit Code: Empty Reply | 52 | `CURLE_GOT_NOTHING` in `curl/curl.h` | Remote server closed connection immediately after receiving request headers. |
| Exit Code: Peer Verification | 60 | `CURLE_PEER_FAILED_VERIFICATION` in `curl/curl.h` | Untrusted CA, expired certificate, or SNI hostname mismatch. |
| `-d` Stripped Bytes | 15 bytes (vs 18 bytes raw) | Measured in lab (`curl_in_depth.bats`) | Proof that `-d @file` strips all newlines across 3 lines of 5 bytes plus newline. |

## Portability

The table below documents how `curl` features and integration behaviors vary across POSIX shells, operating systems, and `curl` release generations (as of 2026-11).
The feature version thresholds come from the [man page](https://curl.se/docs/manpage.html); the `pipefail` and array cells for shells were measured in the shell matrix (Debian 13 and Alpine 3.22 images, macOS host), by running `set -o pipefail` and `h=(-H a); printf '%s,' "${h[@]}"` in each shell.

| Environment / Shell | `curl` Minimum Version | `--fail-with-body` (7.76.0+) | `--json` (7.82.0+) | `-w '%{json}'` (7.70.0+) | `set -o pipefail` Support | Header Array Expansion |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| macOS 15+ (Apple Default) | `curl` 8.7.1 in macOS 15.0 to 15.4 (Apple `curl-158` and `curl-160` source tags); macOS 27.3 ships 8.14.1 with LibreSSL 3.3.6 (measured) | Supported | Supported | Supported | Supported in `zsh` and `/bin/bash` | Native in `zsh` and `/bin/bash` 3.2 (`"${headers[@]}"`) |
| macOS 10.15 (Legacy) | `curl` 7.64.1 (Apple `curl-118` source tag for macOS 10.15) | Unsupported (Fails) | Unsupported (Fails) | Unsupported (Fails) | Supported in `/bin/bash` 3.2 | Supported in `/bin/bash` 3.2 and `zsh` (`"${headers[@]}"`; bash 3.2.57 measured) |
| Debian 12 / Ubuntu 24.04 | `curl` 7.88.1 in Debian 12 ([packages.debian.org](https://packages.debian.org/bookworm/curl)); 8.5.0 in Ubuntu 24.04 ([packages.ubuntu.com](https://packages.ubuntu.com/noble/curl)) | Supported | Supported | Supported | Debian 13's patched `dash` 0.5.12-12 accepts `pipefail` (measured), upstream `dash` 0.5.12 rejects it; use `bash` for portability | Supported in `bash` (`"${headers[@]}"`) |
| Alpine Linux 3.20+ | `curl` 8.14.1 in v3.20 `main` (as of 2026-11, [pkgs.alpinelinux.org](https://pkgs.alpinelinux.org/packages?name=curl&branch=v3.20)) / OpenSSL | Supported | Supported | Supported | Supported in BusyBox `ash` (1.37.0 measured) | `ash` lacks arrays; pass via stdin/config |
| BusyBox minimal container | Built-in `wget` (No `curl`) | Unsupported (`wget` only) | Unsupported | Unsupported | Built-in `ash` supports `pipefail` (1.37.0 measured) | Positional parameters `"$@"` only |
| FreeBSD 14.1 | `curl` from ports or `pkg` (`ftp/curl` is 8.23.0 on the quarterly branch as of 2026-11, [FreshPorts](https://www.freshports.org/ftp/curl/)) | Supported | Supported | Supported | Supported in `/bin/sh` (`pipefail` is documented in the 14.1 `sh(1)` man page and `bin/sh/sh.1` of the `releng/14.1` branch) | Supported in `sh` via positional params |
| GNU `bash` (3.2 to 5.3) | N/A (Host dependent) | N/A | N/A | N/A | Supported (`set -o pipefail`) | Supported (`"${headers[@]}"`) |
| `dash` 0.5.12 | N/A (Host dependent) | N/A | N/A | N/A | Unsupported upstream (`set: Illegal option -o pipefail` on Alpine); Debian 13's patched 0.5.12-12 accepts it | Unsupported; use positional `set --` |
| `mksh` R59 | N/A (Host dependent) | N/A | N/A | N/A | Supported (`set -o pipefail`) | Supported (`"${headers[@]}"`) |
| `posh` 0.14.1 | N/A (Host dependent) | N/A | N/A | N/A | Unsupported (`set: pipefail: bad option`) | Unsupported; use positional `set --` |
| `yash` 2.58.1 | N/A (Host dependent) | N/A | N/A | N/A | Supported (`set -o pipefail`) | Supported (`"${headers[@]}"` in native) |
| `ksh93u+m` 1.0.10 | N/A (Host dependent) | N/A | N/A | N/A | Supported (`set -o pipefail`) | Supported (`"${headers[@]}"`) |

## Worked example

The worked example below is the lab's `curl_probe.sh` reproduced verbatim from [lab](../labs/09-curl-in-depth/).
The probe script `curl_probe.sh` exercises HTTP status code handling, JSON payload transmission, write-out metrics extraction, URL globbing safety, and secure credential passing via configuration streams.

```sh
#!/bin/sh
# curl_probe.sh: probe curl behavior under various option combinations.
# Usage: curl_probe.sh <mode> <port> [args...]

set -eu

mode="${1:-}"
port="${2:-}"
shift 2 2>/dev/null || true

case "$mode" in
  probe_status)
    url_path="${1:-/status/200}"
    flag="${2:-none}"
    body_file="$(mktemp "${TMPDIR:-/tmp}/curl_body.XXXXXX")"

    rc=0
    case "$flag" in
      fail)
        curl -s -f -o "$body_file" "http://127.0.0.1:$port$url_path" >/dev/null 2>&1 || rc=$?
        ;;
      fail_with_body)
        curl -s --fail-with-body -o "$body_file" "http://127.0.0.1:$port$url_path" >/dev/null 2>&1 || rc=$?
        ;;
      none)
        curl -s -o "$body_file" "http://127.0.0.1:$port$url_path" >/dev/null 2>&1 || rc=$?
        ;;
      *)
        rm -f "$body_file"
        echo "unknown flag" >&2
        exit 1
        ;;
    esac

    body="$(cat "$body_file")"
    rm -f "$body_file"
    printf 'exit_code=%d\n' "$rc"
    printf 'body=%s\n' "$body"
    ;;

  probe_writeout)
    out="$(curl -s -o /dev/null -w 'code=%{http_code} size=%{size_download} type=%{content_type}\n' "http://127.0.0.1:$port/status/200")"
    printf '%s\n' "$out"
    ;;

  probe_payload)
    file="$1"
    tmp_d="$(mktemp "${TMPDIR:-/tmp}/curl_d.XXXXXX")"
    tmp_bin="$(mktemp "${TMPDIR:-/tmp}/curl_bin.XXXXXX")"

    # shellcheck disable=SC2086 # intentional curl arguments
    curl -s -d @"$file" -o "$tmp_d" "http://127.0.0.1:$port/echo_body"
    curl -s --data-binary @"$file" -o "$tmp_bin" "http://127.0.0.1:$port/echo_body"

    d_len="$(wc -c <"$tmp_d" | tr -d ' ')"
    bin_len="$(wc -c <"$tmp_bin" | tr -d ' ')"
    rm -f "$tmp_d" "$tmp_bin"

    printf 'd_len=%s\n' "$d_len"
    printf 'bin_len=%s\n' "$bin_len"
    ;;

  probe_globoff)
    # Test curl URL globbing failure on brackets vs --globoff
    rc_no_g=0
    curl -s -o /dev/null "http://127.0.0.1:$port/status/200?filter[id]=1" >/dev/null 2>&1 || rc_no_g=$?

    rc_g=0
    curl -s -g -o /dev/null "http://127.0.0.1:$port/status/200?filter[id]=1" >/dev/null 2>&1 || rc_g=$?

    printf 'no_g_exit=%d\n' "$rc_no_g"
    printf 'with_g_exit=%d\n' "$rc_g"
    ;;

  probe_config)
    token="$1"
    # Pass credentials via config on stdin to avoid ps inspection
    hdr="$(printf 'header = "Authorization: Bearer %s"\n' "$token" | curl -s -K - "http://127.0.0.1:$port/check_headers")"
    case "$hdr" in
      *"Authorization: Bearer $token"*)
        printf 'auth_sent=yes\n'
        ;;
      *)
        printf 'auth_sent=no\n'
        ;;
    esac
    ;;

  probe_headers)
    hdr="$(curl -s -H "Accept:" -H "X-Custom;" "http://127.0.0.1:$port/check_headers")"
    case "$hdr" in
      *"Accept:"*)
        printf 'accept_omitted=no\n'
        ;;
      *)
        printf 'accept_omitted=yes\n'
        ;;
    esac

    case "$hdr" in
      *"X-Custom:"*)
        printf 'custom_sent=yes\n'
        ;;
      *)
        printf 'custom_sent=no\n'
        ;;
    esac
    ;;

  probe_redirect)
    # Test redirect handling with -L
    out="$(curl -s -L "http://127.0.0.1:$port/redirect")"
    printf 'redirect_body=%s\n' "$out"
    ;;

  probe_x_redirect)
    # -X POST -d -L keeps the POST verb after a redirect; plain -d -L switches to GET
    for code in 301 302 303; do
      x="$(curl -s -L -X POST -d x=1 "http://127.0.0.1:$port/redir/$code")"
      d="$(curl -s -L -d x=1 "http://127.0.0.1:$port/redir/$code")"
      printf 'x_%s=%s\n' "$code" "$x"
      printf 'd_%s=%s\n' "$code" "$d"
    done
    ;;

  *)
    echo "Usage: $0 <mode> <port> [args...]" >&2
    exit 1
    ;;
esac
```

Running the corresponding test suite against `http_mock` produces the verified output below (reproduced with `bats` on the macOS host with curl 8.22.0, as of 2026-11):

```text
1..10
ok 1 curl exits 0 on HTTP 200 and captures response body
ok 2 curl exits 0 on HTTP 404 by default but exits 22 with -f
ok 3 curl --fail-with-body exits 22 on HTTP 500 while preserving response body
ok 4 curl -w extracts HTTP status code, download size, and content type
ok 5 curl -d strips newlines from payload files while --data-binary preserves them
ok 6 unquoted URL brackets fail with exit 3 unless -g (--globoff) is passed
ok 7 curl -K - passes bearer token via stdin avoiding process table leakage
ok 8 curl -H empty header removes default while semicolon sends empty value
ok 9 curl -L follows 303 redirect to destination URL
ok 10 curl -X POST -d -L keeps POST without a body after 301, 302, and 303 while -d -L sends GET
```

## Pitfalls

> [!warning] A variable named `path` in a script that zsh may run
> Trigger: a URL-building script assigns `path=/status/200` and then runs `mktemp` or `curl`, and is run by native zsh.
> Symptom: zsh ties the lowercase array `path` to `PATH`, so the assignment replaces the command search path and the next external command fails with `command not found: mktemp`; the lab's probe hit exactly this under zsh 5.9 in both matrix images.
> Fix: name it `url_path` (as `curl_probe.sh` now does), and avoid `path`, `cdpath`, `fpath`, and `manpath` as variable names in any script that zsh might run.

> [!warning] Method Override Breaking HTTP Redirects with `-X POST`
> Trigger: Specifying `-X POST` alongside `-L` / `--location` to follow HTTP redirects.
> Symptom: Upon receiving a `301`, `302`, or `303 See Other` response, `curl` transmits a `POST` request to the target URL with no body and no `Content-Length` (measured with curl 8.22.0), typically causing the server to return 400 Bad Request or 405 Method Not Allowed, or to act on an empty POST.
> Fix: Do not pass `-X POST`.
> Use `-d "payload"`, `--data-binary @file`, or `--json "payload"`, which configure `CURLOPT_POST` and allow `libcurl` to cleanly rewrite the method to `GET` on 301, 302, and 303 responses as RFC 9110 Sections 15.4.2 to 15.4.4 permit; when a custom method is truly needed, use `-X` with `--follow` (curl 8.16.0+) instead of `-L`.

> [!warning] Silent Failures Caused by Bare `-s`
> Trigger: Invoking `curl -s <url>` in automated pipelines or scripts.
> Symptom: When DNS lookups fail, network cables drop, or TLS handshakes fail, `curl -s` suppresses ALL diagnostics on stderr, resulting in empty stdout and silent pipeline continuation unless `$?` is tested immediately.
> Fix: Always pair `-s` with `-S` (`curl -sS <url>`).
> This suppresses the progress bar while preserving critical diagnostic error messages on standard error if the transfer fails.

> [!warning] HTTP 4xx and 5xx Errors Exiting Zero
> Trigger: Relying on `curl <url> | jq .data` in shell scripts with `set -e`.
> Symptom: When the remote API returns `404 Not Found` or `500 Server Error`, `curl` writes the HTML or JSON error body to stdout and exits with status 0, allowing downstream pipeline stages to execute with corrupted or missing data.
> Fix: Pass `--fail-with-body` (curl 7.76.0+) so that HTTP status codes `>= 400` cause `curl` to exit with status 22 while preserving the response payload for diagnostic logging.
> On older `curl` versions, inspect `%{http_code}` via `-w`.

> [!warning] Payload Corruption via `-d` Newline Stripping
> Trigger: Using `-d @data.json` or `-d @private.key` to upload formatted or cryptographic files.
> Symptom: `curl` silently strips all `\r`, `\n`, and null bytes from the file before transmitting it, corrupting cryptographic signatures, JSON line formatting, and YAML indentation.
> Fix: Use `--data-binary @filename` to preserve all byte sequences and newlines verbatim, or use `--json @filename` (curl 7.82.0+) for JSON documents.

> [!warning] Arbitrary File Disclosure via Leading `@` in `-d`
> Trigger: Passing untrusted user input directly into `-d "$INPUT"`.
> Symptom: If the user-supplied string begins with `@`, `curl` treats the string as a filesystem path, reads the local file, and transmits its content as the HTTP request body (e.g. `@/etc/passwd`).
> Fix: Use `--data-raw "$INPUT"`, which completely disables file interpolation and treats all leading `@` characters as literal payload text.

> [!warning] Credential Exposure in Process Tables
> Trigger: Passing authentication secrets via `-u user:pass` or `-H "Authorization: Bearer $TOKEN"`.
> Symptom: Any unprivileged user or monitoring daemon on the same system can inspect the secret via `ps aux`, `top`, or `/proc/$PID/cmdline`.
> Fix: Pass authentication credentials via a configuration stream using `--config -` (`-K -`) piped from stdin, or use a restricted `.netrc` file (`chmod 0600`).

> [!warning] Malformed URL Aborts on REST Query Parameters with Brackets
> Trigger: Fetching URLs containing brackets without glob disabling, e.g. `curl "https://api.example.com/items?filter[id]=1"`.
> Symptom: `curl` attempts to parse `[id]` as an internal character set range for URL expansion, fails, and terminates immediately with exit status `3` (`CURLE_URL_MALFORMAT`).
> Fix: Pass `-g` / `--globoff` to disable `curl`'s internal URL globbing parser.

> [!warning] Pipeline Crashes from Broken Pipes (Exit Code 23)
> Trigger: Piping a large `curl` download into a utility that closes stdin early (`curl -sS https://example.com/large.csv | head -n 5`) under `set -o pipefail`.
> Symptom: When `head` terminates, `curl`'s write callback encounters `EPIPE` and terminates with exit code 23 (`CURLE_WRITE_ERROR`), aborting the script under `set -e`.
> Fix: Handle exit status 23 explicitly in pipeline error traps: `curl -sS ... | head -n 5 || { rc=$?; [ "$rc" -eq 23 ] || exit "$rc"; }`.

> [!warning] `.curlrc` Evaluation Overriding Script Arguments
> Trigger: Placing `-q` anywhere other than the first command-line argument (`argv[1]`).
> Symptom: If `-q` is passed as the second argument (`curl -sS -q https://...`), `operate()` in `tool_operate.c` sees that `argv[1]` is not `-q` or `--disable` and parses `.curlrc` BEFORE reading command-line options, while the late `-q` itself is a silent no-op, allowing user-configured proxies, timeouts, or headers to hijack script behavior.
> Fix: Ensure `-q` is strictly the FIRST operand: `curl -q -sS https://...`.

> [!warning] Server-Chosen Filenames via `-O -J`
> Trigger: Using `-O` (`--remote-name`) with `-J` (`--remote-header-name`) when downloading from untrusted origins.
> Symptom: A malicious server sends a `Content-Disposition: attachment; filename="../../.bashrc"` header; current curl strips the path, so the attack becomes a file named `.bashrc` in the current directory (or `--output-dir`), and it refuses to overwrite an existing file unless `--clobber` is given ([man page](https://curl.se/docs/manpage.html#-J)), but a rogue name that is absent and later loaded automatically (a dotfile in a home-directory working directory, or a DLL on Windows, as the man page warns) still lands.
> Fix: Restrict downloads using `--output-dir /safe/path`, never combine `-J` with `--clobber` on untrusted endpoints, and prefer explicit output destinations with `-o filename`.

## Security and robustness

Hardening `curl` in production infrastructure requires addressing transport integrity, secret management, memory safety, and least privilege:

### 1. Transport Layer Security and Host Verification
By default, `curl` verifies peer TLS certificates against the system CA bundle and ensures that the server certificate matches the SNI hostname.
Never pass `-k` / `--insecure` in production scripts.
Disabling peer verification strips all authenticity guarantees, allowing any attacker with local network access, ARP spoofing, or DNS control to execute a Man-in-the-Middle (MITM) attack, decrypting traffic and injecting malicious payloads.
When working with private corporate PKI, specify custom trust anchors explicitly using `--cacert /etc/ssl/certs/corporate-ca.crt` or `--capath /etc/ssl/certs/`.

In environments requiring mutual authentication (mTLS), `curl` supports client certificates via `--cert /path/to/client.crt` and `--key /path/to/client.key`.
Ensure private key files are strictly permissioned (`chmod 0400`) and owned by the execution user.

### 2. SOCKS5 Heap Buffer Overflow (CVE-2023-38545)
A critical security incident in `curl`'s history illustrates the danger of boundary conditions in network protocols.
In libcurl versions 7.69.0 through 8.3.0 ([curl advisory](https://curl.se/docs/CVE-2023-38545.html)), when configured to pass hostnames to a SOCKS5 proxy via `socks5h://`, `curl` copied hostnames into an internal heap buffer.
RFC 1928 Section 5 bounds SOCKS5 domain names to 255 octets, because a single length octet precedes the name.
When a destination hostname exceeded 255 bytes, `curl` switched to local name resolution and intended to pass only the resolved address to the proxy.
However, due to a state tracking bug in `lib/socks.c`, the local variable meaning "let the proxy resolve the name" could get the wrong value during a slow SOCKS5 handshake, so the oversized hostname was copied into the target buffer: the heap-based download buffer that libcurl reuses for SOCKS negotiation (16 kB by default; the curl tool sets 102400 bytes), triggering a heap buffer overflow (CWE-122).
The advisory notes that the curl tool was exploitable only when `--limit-rate` was set below 65541 bytes per second, because only then is its buffer small enough; libcurl applications with the default buffer size were exposed directly.
Production environments hardened against CVE-2023-38545 must ensure `curl` is patched to `>= 8.4.0`, where an overlong name returns an error instead of switching to local resolution (as of 2026-11).

### 3. Credential Hygiene and Process Boundary Isolation
Passing secrets through shell command arguments leaks sensitive tokens into the host process table.
Any local account executing `ps aux` or reading `/proc/<pid>/cmdline` can capture OAuth bearer tokens, basic auth credentials, or private API keys.
Production scripts must enforce zero command-line credential exposure:

```sh
# Defective: Token exposed in process listing
curl -sS -H "Authorization: Bearer $SECRET_TOKEN" https://api.internal.net/v1/data

# Hardened: Token passed via stdin configuration stream
printf 'header = "Authorization: Bearer %s"\n' "$SECRET_TOKEN" | \
  curl -q -sS -K - https://api.internal.net/v1/data
```

For persistent service accounts, store credentials in a dedicated `.netrc` file (`~/.netrc` or via `--netrc-file /etc/service.netrc`).
Unlike `ftp(1)`, `curl` does not check `.netrc` permissions: the [man page](https://curl.se/docs/manpage.html#-n) states that it "does not complain if that file does not have the right permissions", so the script must enforce the restriction itself (for example by running `chmod 0600` on the file before each use).

### 4. Unix Domain Sockets and Privilege Boundaries
When interacting with local daemon APIs (such as the Docker daemon `/var/run/docker.sock` or containerd), `curl` supports Unix domain sockets via `--unix-socket <path>` (added in 7.40.0) and `--abstract-unix-socket <path>` (Linux abstract namespace, added in 7.53.0), as recorded by `Added:` in `docs/cmdline-opts/unix-socket.md` and `abstract-unix-socket.md` in the curl source tree.
Accessing `/var/run/docker.sock` over HTTP grants complete root-equivalent control over the host.
Never grant a script access to the Docker socket unless it runs inside an isolated, unprivileged container with user namespaces enabled.
When invoking `curl` against a Unix domain socket, specify a dummy HTTP host header:

```sh
curl -sS --unix-socket /var/run/docker.sock http://localhost/v1.41/containers/json
```

## The principal's view

A staff-plus engineer approaches `curl` not as a casual command-line utility, but as an architectural component with clear trade-offs between simplicity, maintainability, and resource utilization.

### 1. The Decision Matrix: CLI vs Native Client Libraries
When evaluating whether to execute HTTP requests via `curl` CLI or a compiled runtime (Go, Rust, Java, Python):

- Use `curl` CLI when:
  1. Authoring bootstrapping scripts, container entrypoints, and infrastructure deployment hooks where external runtimes are unavailable.
  2. Performing active network path diagnostics, latency tracing, and origin validation using `--resolve` and `--write-out` without altering application code.
  3. Composing simple, inspectable, decoupled Unix pipelines where output streams pipe directly into tools such as [[jq-Language\|jq]] or [[DuckDB-from-the-Shell\|DuckDB]].

- Transition away from `curl` CLI to an application runtime when:
  1. Transaction Volume Exceeds Single-Digit RPS: Each `curl` invocation incurs `fork(2)`, `execve(2)`, dynamic link resolution, and TLS handshake latency (process start alone measured at a median of about 10 ms for `/usr/bin/curl` fetching `file:///dev/null` on a macOS host, as of 2026-11, before any TCP or TLS round trip is added).
  Spawning hundreds of `curl` processes per second wastes CPU cycles and exhausts ephemeral port ranges.
  2. Complex State Machines and Retries: If a pipeline requires exponential backoff with jitter, circuit breaking, bidirectional streaming, or transactional multi-request rollbacks, a shell script becomes unmaintainable.
  Transition to a dedicated program as detailed in [[When-to-Stop-Using-Text-Tools\|When to Stop Using Text Tools]].
  3. Structured Concurrency: While `curl -Z` (`--parallel`) provides bulk multi-transfer capabilities, it lacks fine-grained stream synchronization, thread pools, and structured cancellation semantics.

### 2. Standardizing the Enterprise Shell Wrapper
To ensure consistent reliability across large engineering organizations, define an immutable set of default flags for automated execution.
Any production script calling `curl` should enforce the following template:

```sh
# Standard Staff-Engineered curl Invocations:
# 1. -q: Disables user .curlrc override (MUST be first argument)
# 2. -sS: Silent progress meter, loud error messages to stderr
# 3. --fail-with-body: Fail with status 22 on HTTP 4xx/5xx while outputting response
# 4. -m 30: Bound the total operation time to 30 seconds
# 5. --connect-timeout 5: Bound TCP/TLS connection setup to 5 seconds
# 6. -g: Disable URL globbing so query brackets do not trigger exit 3
curl -q -sS --fail-with-body -m 30 --connect-timeout 5 -g "https://api.example.com/v1/items"
```

## Interview questions

> [!question] L5: What is the difference between `curl -s` and `curl -sS`, and why should production scripts always prefer the latter?
>
> > [!success]- Answer
> > The `-s` (`--silent`) flag disables both the interactive progress meter and all diagnostic error messages printed to standard error.
> > If a network failure, DNS error, or TLS handshake termination occurs, `curl -s` produces no output on stderr, leaving operators with no visibility into the root cause.
> > Adding `-S` (`--show-error`) instructs `curl` to remain silent during successful operations but output explicit diagnostic error messages to standard error whenever a transfer fails.
> > Production scripts should always use `curl -sS` to maintain quiet stdout pipelines while ensuring errors are captured in system logs.
> >
> > Follow-up: What happens if an API returns an HTTP 500 status code when invoked with `curl -sS`?

> [!question] L5: Why does `curl https://api.example.com/endpoint | jq .data` succeed with exit status 0 even when the server returns a 404 or 500 error?
>
> > [!success]- Answer
> > By default, `curl` evaluates exit status strictly based on transport and protocol layer completion; an HTTP 404 or 500 is a valid HTTP transaction, so `curl` exits 0.
> > In standard POSIX shells, the pipeline's exit status is determined solely by the last command (`jq`), masking upstream failures unless `pipefail` is enabled.
> > To make `curl` fail on HTTP errors while retaining the response body for inspection, scripts must pass `--fail-with-body` (exit code 22).
> >
> > Follow-up: How does `--fail-with-body` differ from legacy `-f` / `--fail`?

> [!question] L6: Predict the output and behavior of the following command when `api.example.com` responds with an HTTP 303 redirect to `https://cdn.example.com/item`:
> `curl -L -X POST -d '{"id":123}' https://api.example.com/create`
>
> > [!success]- Answer
> > The request will typically fail at the redirect target because `-X POST` sets `CURLOPT_CUSTOMREQUEST`, which `-L` applies to every request.
> > While RFC 9110 Section 15.4.4 lets the user agent follow an HTTP 303 See Other with a `GET` (or `HEAD`) retrieval, `curl`'s custom request override forces the outgoing verb to remain `POST`.
> > Because `libcurl`'s internal state machine switched to GET, it does not re-transmit the payload, resulting in an empty POST request with no `Content-Length` sent to `cdn.example.com` (measured with curl 8.22.0 against a local server).
> > The CDN server will typically reject the empty POST with HTTP 405 Method Not Allowed or 400 Bad Request.
> >
> > Follow-up: How should the command be rewritten to allow RFC-compliant redirect method rewriting?

> [!question] L6: Debug this script: An engineer writes the following script to monitor an endpoint, but it occasionally fails with exit code 3 or hangs indefinitely:
> `curl -s "http://internal.service:8080/query?tags[env]=prod&limit=10"`
>
> > [!success]- Answer
> > The script suffers from two critical failure modes: URL globbing and missing timeouts.
> > First, `curl` enables URL globbing by default, interpreting `[env]` as an invalid character set range, which causes `curl` to terminate immediately with exit code 3 (`CURLE_URL_MALFORMAT`).
> > Second, the command specifies neither `--connect-timeout` nor `-m` / `--max-time`, allowing network partitions or hung backend sockets to block the script indefinitely (default connect timeout is 300 seconds).
> > The fix is to add `-g` (`--globoff`) to disable URL globbing, and configure `-m 10 --connect-timeout 2`.
> >
> > Follow-up: If the query string contained an unquoted `&` in the shell, what would happen?

> [!question] L6: Explain the mechanism behind exit code 23 (`CURLE_WRITE_ERROR`) when running `curl -sS https://example.com/stream.json | jq -r .id | head -n 1` under `set -o pipefail`.
>
> > [!success]- Answer
> > When `head -n 1` receives its first line, it exits immediately, causing the kernel to close its standard input file descriptor.
> > Downstream in the pipeline, `jq` attempts to write to the broken pipe and terminates, closing the pipe between `curl` and `jq`.
> > When `curl` attempts to write the next buffered chunk of data to stdout via `fwrite(3)`, the write operation fails with `EPIPE`, because the tool ignores `SIGPIPE` (`src/tool_main.c`) instead of dying with status 141.
> > `tool_write_cb` detects that `fwrite` did not consume the requested buffer bytes, aborts the transfer, and exits with status 23.
> >
> > Follow-up: How do you safely handle exit status 23 in an automated bash script running under `set -e` and `set -o pipefail`?

> [!question] L7: How does `curl` manage connection pooling across multiple transfers, and what specific attributes invalidate connection reuse in `lib/conncache.c`?
>
> > [!success]- Answer
> > `libcurl` maintains an in-memory pool of active and idle connections, keyed by destination, in `lib/conncache.c`.
> > When a transfer initiates, `url_find_or_create_conn()` in `lib/url.c` searches the pool, and `url_match_conn()` with its `url_match_*()` helpers accepts only a connection matching protocol scheme, host, port, proxy settings, interface bindings, and TLS parameters.
> > A cached connection is not reused if the remote peer closed the socket (checked by `Curl_conn_is_alive()` before reuse), if authentication identities differ, or if TLS SNI parameters mismatch.
> > For HTTP/2 and HTTP/3, the connection cache enables multiplexing, attaching new stream identifiers to existing active connections rather than creating new TCP/QUIC sockets.
> >
> > Follow-up: Why does using NTLM authentication restrict connection reuse across different authenticated requests in `libcurl`?

> [!question] L7: Describe the vulnerability mechanism of CVE-2023-38545 (the SOCKS5 heap buffer overflow in `curl`).
>
> > [!success]- Answer
> > In libcurl 7.69.0 through 8.3.0, when resolving hostnames through a SOCKS5 proxy using `socks5h://`, `curl` limits remote domain names to 255 octets per RFC 1928.
> > If an application passed a hostname longer than 255 octets, `curl`'s state machine switched to local DNS resolution instead of remote SOCKS5 resolution.
> > However, during a slow SOCKS5 handshake in `lib/socks.c`, the local variable that records "let the proxy resolve the name" could get the wrong value, so `curl` took the remote-resolve path anyway.
> > It then copied the oversized hostname (libcurl accepts up to 65535 bytes) into the heap-based download buffer reused for SOCKS negotiation (16 kB by default), resulting in an exploitable heap buffer overflow, per the [curl advisory](https://curl.se/docs/CVE-2023-38545.html); 8.4.0 returns an error instead.
> >
> > Follow-up: How does `CURL_MAX_INPUT_LENGTH` relate to boundary checking in `libcurl`?

> [!question] L7: An engineer proposes replacing all internal service-to-service RPCs with shell scripts executing `curl` piped to `jq`. What is your architectural assessment?
>
> > [!success]- Answer
> > The proposal is architecturally unviable for production service-to-service communication due to process overhead, lack of connection persistence, and fragile error semantics.
> > Each `curl` invocation creates a new process via `fork(2)` and `execve(2)`, links dynamic libraries, and performs a full TCP and TLS handshake: process start alone was measured at a median of about 10 ms on a macOS host (as of 2026-11), and each handshake adds at least one network round trip for TCP plus one for TLS 1.3.
> > Shell pipelines cannot pool connections across separate script invocations, resulting in ephemeral port exhaustion and excessive socket setup overhead under high concurrency.
> > Furthermore, shell pipelines lack structured concurrency, distributed tracing propagation (e.g. W3C tracecontext), backpressure, and transactional cancellation.
> >
> > Follow-up: What is the appropriate use case for `curl` within a microservice architecture?

## Related

Prerequisites: [[DuckDB-from-the-Shell]]

Next: [[HTTP-Retries-and-Timeouts-with-curl]]

See also: [[jq-Language]], [[jq-Paths-and-Updates]], [[When-to-Stop-Using-Text-Tools]], [[Field-Splitting-and-IFS]], [[Double-Bracket-Conditional]]

API Engineering goes deeper in [[20-API-Engineering/README|API Engineering]]: [[20-API-Engineering/01-HTTP-Semantics-and-Wire-Protocols/README|HTTP Semantics and Wire Protocols]], [[20-API-Engineering/02-TLS-Connections-and-Intermediaries/README|TLS Connections and Intermediaries]], [[20-API-Engineering/25-Interview-Drills-and-Design-Reviews/README|Interview Drills and Design Reviews]]; start with [[HTTP-Message-Abstraction-RFC-9110]], [[HTTP-1-1-Framing-Keep-Alive-and-Chunked-Encoding]], [[Alt-Svc-and-HTTP-Version-Negotiation]].

## Further reading

- [RFC 9110: HTTP Semantics](https://www.rfc-editor.org/rfc/rfc9110) - The authoritative standard defining HTTP methods, status codes, header fields, and redirect rules.
- [RFC 9112: HTTP/1.1](https://www.rfc-editor.org/rfc/rfc9112) - The wire framing and connection management specification for HTTP/1.1.
- [RFC 9113: HTTP/2](https://www.rfc-editor.org/rfc/rfc9113) - Binary framing, multiplexing, and header compression (HPACK) standard.
- [RFC 9000: QUIC](https://www.rfc-editor.org/rfc/rfc9000) - UDP-based multiplexed and secure transport protocol.
- [RFC 9114: HTTP/3](https://www.rfc-editor.org/rfc/rfc9114) - HTTP mapping over the QUIC transport protocol.
- [Everything curl by Daniel Stenberg](https://everything.curl.dev/) - The definitive open-source reference guide written by `curl`'s creator.
- [curl Source Code Repository](https://github.com/curl/curl) - Primary implementation repository containing `src/tool_*.c` and `lib/`.
- [Unnecessary Use of curl -X](https://daniel.haxx.se/blog/2015/09/11/unnecessary-use-of-curl-x/) - Technical postmortem by Daniel Stenberg on the pitfalls of custom request overrides.
- [NVD CVE-2023-38545 Advisory](https://nvd.nist.gov/vuln/detail/CVE-2023-38545) - Vulnerability record for the SOCKS5 heap buffer overflow flaw.
- [POSIX.1-2024 Networking Interfaces](https://pubs.opengroup.org/onlinepubs/9799919799/) - Standard definitions for `getaddrinfo`, `socket`, `connect`, and `poll`.
